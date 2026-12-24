import Foundation
import Testing
import WorkoutCore
@testable import Roundsmith

/// Records what the view model asks of the audio layer.
@MainActor
final class FakeAudio: CuePlaying {
    enum Call: Equatable {
        case begin
        case schedule(cues: [Cue], immediate: Cue?, now: Date, deadline: Date?)
        case end
    }

    var onSignal: ((CueAudioSignal) -> Void)?
    var status = SoundStatus()
    var isPlayingOut = false
    var calls: [Call] = []
    var prepared: [String] = []
    var prepareCount = 0

    func prepare(phrases: [String], settings: CueSettings) async {
        prepared = phrases
        prepareCount += 1
    }
    func begin() { calls.append(.begin) }
    func schedule(_ cues: [Cue], immediate: Cue?, now: Date, deadline: Date?) {
        calls.append(.schedule(cues: cues, immediate: immediate, now: now, deadline: deadline))
    }
    func end() { calls.append(.end) }

    /// The schedules asked for, oldest first.
    var schedules: [(cues: [Cue], immediate: Cue?, now: Date, deadline: Date?)] {
        calls.compactMap { call -> (cues: [Cue], immediate: Cue?, now: Date, deadline: Date?)? in
            if case .schedule(let cues, let immediate, let now, let deadline) = call {
                return (cues, immediate, now, deadline)
            }
            return nil
        }
    }

    var endCount: Int { calls.filter { $0 == .end }.count }
    var beginCount: Int { calls.filter { $0 == .begin }.count }
}

/// A sleep the test ends itself: it records how long was asked for and waits until `wake()`. A cancelled
/// wait is not ended by the cancel, as a real sleep would be, so a test can wake it afterwards and see
/// that the view model does nothing with it.
@MainActor
final class SleepGate {
    private(set) var waits: [TimeInterval] = []
    private var sleepers: [CheckedContinuation<Void, Never>] = []

    var sleeping: Int { sleepers.count }

    func sleep(_ seconds: TimeInterval) async {
        waits.append(seconds)
        await withCheckedContinuation { sleepers.append($0) }
    }

    /// Ends the oldest wait.
    func wake() {
        guard !sleepers.isEmpty else { return }
        sleepers.removeFirst().resume()
    }

    func wakeAll() {
        while !sleepers.isEmpty {
            wake()
        }
    }
}

/// Lets every task that is ready on the main actor run. Everything these tests wait for is on the main
/// actor, so no time passes.
@MainActor
func settle() async {
    for _ in 0..<200 {
        await Task.yield()
    }
}

@MainActor
final class FakeHaptics: HapticPlaying {
    var played: [WorkoutHaptic] = []
    func play(_ haptic: WorkoutHaptic) { played.append(haptic) }
}

@MainActor
final class FakeScreen: ScreenAwakeControlling {
    var calls: [Bool] = []
    func setAwake(_ on: Bool) { calls.append(on) }
}

// The workout every test runs (95 s):
// 0 Warm 0-10 | 1 A 10-30 (round 1) | 2 Rest 30-40 | 3 B 40-60 (round 2) | 4 Rest 60-70 | 5 A 70-90 (round 3) | 6 Cool 90-95
@MainActor
struct PlayerViewModelTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
    let clock: ManualClock
    let audio = FakeAudio()
    let haptics = FakeHaptics()
    let screen = FakeScreen()
    let gate = SleepGate()

    init() {
        clock = ManualClock(Date(timeIntervalSinceReferenceDate: 1_000))
    }

    private func after(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    private func makeModel(_ workout: Workout? = nil, settings: CueSettings = CueSettings()) -> PlayerViewModel {
        let sample = Workout(name: "Sample", blocks: [
            .step(WorkoutStep(name: "Warm", seconds: 10, kind: .warmUp)),
            .repeating(RepeatBlock(rounds: 3, workSeconds: 20, restSeconds: 10, exercises: ["A", "B"])),
            .step(WorkoutStep(name: "Cool", seconds: 5, kind: .coolDown)),
        ])
        let sleeper = self.gate
        return PlayerViewModel(workout: workout ?? sample, clock: clock, audio: audio, haptics: haptics,
                               screen: screen, settings: settings, sleep: { await sleeper.sleep($0) })
    }

    @Test func startBeginsAudioAndSchedulesTheWholeWorkoutWithTheFirstCueImmediate() throws {
        let model = makeModel()
        model.start()

        #expect(model.state.status == .running)
        #expect(audio.calls.count == 2)
        #expect(audio.calls.first == .begin)
        let schedule = try #require(audio.schedules.first)
        #expect(schedule.immediate == Cue(at: t0, sound: .speech("Warm"), maxDuration: 10))
        #expect(schedule.now == t0)
        // 6 more step names, 3 beeps for each of 7 steps, the finish tones and the finish line.
        #expect(schedule.cues.count == 29)
        #expect(schedule.cues.first == Cue(at: after(7), sound: .countdownBeep(secondsLeft: 3)))
        let last = try #require(schedule.cues.last)
        #expect(last.sound == .speech("Workout complete"))
        #expect(abs(last.at.timeIntervalSince(after(95 + CuePlan.finishSpeechDelay))) < 0.000_001)
        #expect(schedule.deadline == after(95 + PlayerViewModel.releaseGrace))
        #expect(screen.calls == [true])
        #expect(haptics.played == [.stepStart])
    }

    @Test func theLevelFollowsTheClockBetweenTicksAndStandsStillWhilePaused() {
        let model = makeModel()
        #expect(model.stepFraction() == 1)
        model.start()
        clock.advance(by: 4)
        // No tick since: `state` still says the step is full, the level does not.
        #expect(model.state.stepRemaining == 10)
        #expect(abs(model.stepFraction() - 0.6) < 0.000_001)
        // The step is over and no tick has shown the next one: empty, not the next step's full level.
        clock.advance(by: 6.05)
        #expect(model.state.currentStep?.name == "Warm")
        #expect(model.stepFraction() == 0)
        model.tick()
        #expect(model.state.currentStep?.name == "A")
        #expect(abs(model.stepFraction() - 19.95 / 20) < 0.000_001)
        model.pause()
        clock.advance(by: 100)
        #expect(abs(model.stepFraction() - 19.95 / 20) < 0.000_001)
        model.skip()
        #expect(model.stepFraction() == 1)
        model.leave()
        #expect(model.stepFraction() == 0)
    }

    @Test func pauseEndsAudioAndResumeSchedulesFromTheNewEndDate() throws {
        let model = makeModel()
        model.start()
        clock.advance(by: 4)
        model.pause()

        #expect(model.state.status == .paused)
        #expect(audio.calls.last == .end)
        #expect(audio.schedules.count == 1)

        clock.advance(by: 20)
        model.resume()

        #expect(model.state.status == .running)
        #expect(audio.calls.suffix(2).first == .begin)
        #expect(audio.schedules.count == 2)
        let schedule = audio.schedules[1]
        #expect(schedule.immediate == nil)
        // The first beep was due at 7 s; 20 s of pause move it to 27 s.
        #expect(schedule.cues.first == Cue(at: after(27), sound: .countdownBeep(secondsLeft: 3)))
        #expect(schedule.deadline == after(115 + PlayerViewModel.releaseGrace))
        #expect(screen.calls == [true, false, true])
    }

    @Test func skipAndBackWhileRunningAnnounceTheLandedStepInTheSameSchedule() throws {
        let model = makeModel()
        model.start()
        clock.advance(by: 4)
        model.skip()

        #expect(model.state.currentStep?.name == "A")
        var schedule = try #require(audio.schedules.last)
        #expect(schedule.immediate == Cue(at: after(4), sound: .speech("Go, a"), maxDuration: 20))
        #expect(schedule.cues.first == Cue(at: after(21), sound: .countdownBeep(secondsLeft: 3)))

        // One second into "A": back goes to the previous step.
        clock.advance(by: 1)
        model.back()
        #expect(model.state.currentStep?.name == "Warm")
        schedule = try #require(audio.schedules.last)
        #expect(schedule.immediate == Cue(at: after(5), sound: .speech("Warm"), maxDuration: 10))

        // Five seconds into "Warm": back restarts it.
        clock.advance(by: 5)
        model.back()
        #expect(model.state.currentStep?.name == "Warm")
        #expect(model.state.stepSecondsLeft == 10)
        #expect(audio.schedules.count == 4)
        #expect(audio.beginCount == 1)
    }

    @Test func skipOnTheLastStepFinishesAndEndsAudio() {
        let model = makeModel()
        model.start()
        clock.advance(by: 92)
        model.tick()
        audio.isPlayingOut = true
        model.skip()

        #expect(model.state.status == .finished)
        #expect(audio.calls.last == .end)
        #expect(screen.calls.last == false)
    }

    @Test func skipWhilePausedIsSilentAndResumeAnnouncesTheStepOnce() throws {
        let model = makeModel()
        model.start()
        clock.advance(by: 4)
        model.pause()
        let callsAfterPause = audio.calls.count
        model.skip()

        #expect(model.state.status == .paused)
        #expect(model.state.currentStep?.name == "A")
        #expect(audio.calls.count == callsAfterPause)

        model.resume()
        let schedule = try #require(audio.schedules.last)
        #expect(schedule.immediate == Cue(at: after(4), sound: .speech("Go, a"), maxDuration: 20))

        // A second pause and resume owes nothing.
        clock.advance(by: 1)
        model.pause()
        model.resume()
        #expect(audio.schedules.last?.immediate == nil)
    }

    @Test func aLongJumpGivesNoHapticsAndNoNewScheduleAndShowsTheRightStep() {
        let model = makeModel()
        model.start()
        haptics.played = []
        clock.advance(by: 50.7)
        model.tick()

        #expect(model.state.currentStep?.name == "B")
        #expect(model.state.stepSecondsLeft == 10)
        #expect(haptics.played.isEmpty)
        #expect(audio.schedules.count == 1)
    }

    @Test func aJumpPastTheEndFinishesEndsAudioOnceAndLetsTheScreenSleep() {
        let model = makeModel()
        model.start()
        haptics.played = []
        clock.advance(by: 600)
        model.tick()

        #expect(model.state.status == .finished)
        #expect(audio.endCount == 1)
        #expect(screen.calls.last == false)
        #expect(haptics.played.isEmpty)

        model.tick()
        #expect(audio.endCount == 1)
    }

    @Test func freshEventsGiveOneHapticEach() {
        let model = makeModel()
        model.start()
        for seconds in [7.1, 8.1, 9.1, 10.1] {
            clock.set(after(seconds))
            model.tick()
        }
        #expect(haptics.played == [.stepStart, .tick, .tick, .tick, .stepStart])
    }

    @Test func eventsInTheBackgroundGiveNoHaptics() {
        let model = makeModel()
        model.start()
        model.sceneChanged(active: false)
        clock.set(after(7.1))
        model.tick()
        #expect(haptics.played == [.stepStart])
        #expect(screen.calls.last == false)
    }

    @Test func hapticsOffGivesNone() {
        let model = makeModel(settings: CueSettings(haptics: false))
        model.start()
        clock.set(after(7.1))
        model.tick()
        #expect(haptics.played.isEmpty)
    }

    @Test func anInterruptionPausesAndNothingResumesByItself() {
        let model = makeModel()
        model.start()
        clock.advance(by: 4)
        audio.onSignal?(.interrupted)

        #expect(model.state.status == .paused)
        #expect(model.interrupted)
        #expect(audio.calls.last == .end)
        #expect(screen.calls.last == false)

        clock.advance(by: 30)
        model.tick()
        #expect(model.state.status == .paused)
        #expect(model.state.stepSecondsLeft == 6)
        #expect(audio.schedules.count == 1)

        model.resume()
        #expect(!model.interrupted)
        #expect(audio.schedules.count == 2)
    }

    @Test func aRouteChangeSchedulesAgainOnlyWhileRunning() {
        let model = makeModel()
        model.start()
        clock.advance(by: 4)
        audio.onSignal?(.routeChanged)
        #expect(audio.schedules.count == 2)
        #expect(audio.schedules[1].immediate == nil)
        #expect(audio.schedules[1].cues.first == Cue(at: after(7), sound: .countdownBeep(secondsLeft: 3)))

        model.pause()
        audio.onSignal?(.routeChanged)
        #expect(audio.schedules.count == 2)
    }

    @Test func theFinishSoundPlaysOutBeforeAudioEnds() {
        let model = makeModel()
        model.start()
        audio.isPlayingOut = true
        clock.set(after(95.1))
        model.tick()

        #expect(model.state.status == .finished)
        #expect(audio.endCount == 0)

        audio.isPlayingOut = false
        audio.onSignal?(.drained)
        #expect(audio.endCount >= 1)
    }

    @Test func aRouteChangeDuringTheFinishTailEndsAudio() {
        let model = makeModel()
        model.start()
        audio.isPlayingOut = true
        clock.set(after(95.1))
        audio.onSignal?(.routeChanged)

        #expect(model.state.status == .finished)
        #expect(audio.endCount == 1)
        #expect(audio.schedules.count == 1)
    }

    @Test func theDeadlineEndsAudioOnlyWhenTheWorkoutIsOver() {
        let model = makeModel()
        model.start()
        audio.isPlayingOut = true
        clock.advance(by: 50)
        audio.onSignal?(.deadline)
        // Still running: nothing is ended, the rest is scheduled again (which re-arms the deadline).
        #expect(audio.endCount == 0)
        #expect(audio.schedules.count == 2)

        clock.set(after(103))
        audio.onSignal?(.deadline)
        #expect(model.state.status == .finished)
        #expect(audio.endCount == 1)
    }

    @Test func drainedWhileStillRunningSchedulesWhatIsLeft() {
        let model = makeModel()
        model.start()
        clock.advance(by: 12)
        audio.onSignal?(.drained)
        #expect(audio.endCount == 0)
        #expect(audio.schedules.count == 2)
        #expect(audio.schedules[1].cues.first == Cue(at: after(27), sound: .countdownBeep(secondsLeft: 3)))
    }

    @Test func aWorkoutWithNoStepsFinishesAtOnceWithoutBeginningAudio() {
        let model = makeModel(Workout(name: "Empty", blocks: []))
        model.start()
        #expect(model.state.status == .finished)
        #expect(audio.beginCount == 0)
        #expect(audio.schedules.isEmpty)
        #expect(!screen.calls.contains(true))
    }

    @Test func leavingEndsTheWorkoutAndAudioAndLetsTheScreenSleep() {
        let model = makeModel()
        model.start()
        clock.advance(by: 4)
        model.leave()
        #expect(model.state.status == .finished)
        #expect(audio.calls.last == .end)
        #expect(screen.calls == [true, false])
        #expect(haptics.played == [.stepStart])
    }

    @Test func comingBackToTheForegroundCatchesUpInOneStep() {
        let model = makeModel()
        model.start()
        model.sceneChanged(active: false)
        clock.advance(by: 45)
        model.sceneChanged(active: true)
        #expect(model.state.currentStep?.name == "B")
        #expect(screen.calls.last == true)
        #expect(haptics.played == [.stepStart])
    }

    @Test func prepareRendersTheWorkoutsPhrasesAndMakesStartReady() async {
        let model = makeModel()
        #expect(!model.isReady)
        await model.prepare()
        #expect(model.isReady)
        #expect(audio.prepared == ["Warm", "Go, a", "Easy", "Go, b", "Cool", "Workout complete"])
    }

    @Test func aWorkoutStartedBeforeTheVoiceWasReadyIsScheduledAgainWhenItIs() async {
        let model = makeModel()
        model.start()
        clock.advance(by: 4)
        #expect(audio.schedules.count == 1)
        await model.prepare()
        #expect(audio.schedules.count == 2)
        #expect(audio.schedules[1].immediate == nil)
        #expect(audio.schedules[1].cues.first == Cue(at: after(7), sound: .countdownBeep(secondsLeft: 3)))
    }

    @Test func prepareOnAnIdleWorkoutSchedulesNothing() async {
        let model = makeModel()
        await model.prepare()
        #expect(audio.calls.isEmpty)
    }

    @Test func voiceOffSchedulesBeepsOnly() throws {
        let model = makeModel(settings: CueSettings(voice: false))
        model.start()
        let schedule = try #require(audio.schedules.first)
        #expect(schedule.immediate == Cue(at: t0, sound: .stepBeep))
        #expect(schedule.cues.last == Cue(at: after(95), sound: .finishTones))
    }

    // MARK: A run without sound

    @Test func withVoiceAndBeepsOffNothingIsAskedOfTheAudioLayer() async {
        // What an earlier run with sound left in the shared audio layer.
        audio.status = SoundStatus(problem: "Sound off: the audio could not start", voice: "Voice: 3/6 phrases",
                                   voiceIncomplete: true, chosenVoiceMissing: true)
        let model = makeModel(settings: CueSettings(voice: false, beeps: false))

        // Nothing to render, so Start is ready before `prepare` has run, and `prepare` asks for nothing.
        #expect(model.isReady)
        await model.prepare()
        #expect(model.isReady)
        #expect(audio.prepareCount == 0)

        model.start()
        #expect(model.state.status == .running)
        clock.advance(by: 4)
        model.tick()
        model.skip()
        clock.advance(by: 1)
        model.back()
        model.pause()
        clock.advance(by: 30)
        model.skip()
        model.resume()
        audio.onSignal?(.routeChanged)
        audio.onSignal?(.drained)
        audio.onSignal?(.deadline)
        audio.onSignal?(.statusChanged)
        model.sceneChanged(active: false)
        clock.advance(by: 20)
        model.sceneChanged(active: true)
        #expect(model.state.status == .running)

        #expect(audio.beginCount == 0)
        #expect(audio.schedules.isEmpty)
        #expect(audio.prepareCount == 0)
        // The screen still stays awake and taps still come: only sound is off.
        #expect(screen.calls.contains(true))
        #expect(haptics.played.contains(.stepStart))
        // None of the shared layer's old status is shown; the one line says why it is quiet.
        #expect(model.soundStatus == SoundStatus())
        #expect(model.soundLine == PlayerViewModel.soundOffLine)
        #expect(model.voiceLine == nil)

        clock.advance(by: 500)
        model.tick()
        #expect(model.state.status == .finished)
        #expect(audio.beginCount == 0)
        #expect(audio.schedules.isEmpty)
        #expect(screen.calls.last == false)
        #expect(gate.waits.isEmpty)
    }

    @Test func aRunWithSoundWaitsForItsVoiceBeforeStartIsReady() {
        #expect(!makeModel().isReady)
        #expect(!makeModel(settings: CueSettings(voice: false)).isReady)
        #expect(!makeModel(settings: CueSettings(beeps: false)).isReady)
        #expect(makeModel(settings: CueSettings(voice: false, beeps: false, haptics: false)).isReady)
    }

    @Test func theSoundLineSaysWhatTheAudioLayerReports() async {
        let model = makeModel()
        #expect(model.soundLine == nil)
        #expect(model.voiceLine == nil)

        audio.status = SoundStatus(voiceIncomplete: true, chosenVoiceMissing: true)
        audio.onSignal?(.statusChanged)
        #expect(model.soundLine == PlayerViewModel.voiceUnavailableLine)
        #expect(model.voiceLine == PlayerViewModel.voiceMissingLine)

        audio.status = SoundStatus(problem: "Sound off: the audio could not start", voiceIncomplete: true)
        audio.onSignal?(.statusChanged)
        #expect(model.soundLine == "Sound off: the audio could not start")
        #expect(model.voiceLine == nil)
    }

    @Test func aMissingVoiceIsNotMentionedWhenTheVoiceIsOff() {
        let model = makeModel(settings: CueSettings(voice: false))
        audio.status = SoundStatus(chosenVoiceMissing: true)
        audio.onSignal?(.statusChanged)
        #expect(model.voiceLine == nil)
    }

    // MARK: A voice that is ready after Start

    @Test func aLateVoiceWaitsUntilTheFirstCueHasSounded() async {
        let model = makeModel()
        model.start()
        clock.advance(by: 0.2)
        await model.prepare()
        await settle()

        // 0.2 s into "Warm": its cue may be sounding. Nothing is scheduled again yet.
        #expect(audio.schedules.count == 1)
        #expect(gate.waits.count == 1)
        #expect(abs((gate.waits.first ?? 0) - 2.8) < 0.000_001)

        clock.advance(by: 2.8)
        gate.wake()
        await settle()
        #expect(audio.schedules.count == 2)
        #expect(abs(audio.schedules[1].now.timeIntervalSince(after(3))) < 0.001)
        #expect(audio.schedules[1].immediate == nil)
        // The cue times still come from the engine: the first beep is where it always was.
        #expect(audio.schedules[1].cues.first == Cue(at: after(7), sound: .countdownBeep(secondsLeft: 3)))
        #expect(gate.waits.count == 1)
        #expect(model.state.status == .running)
    }

    @Test func aLateVoiceInsideTheCountdownWaitsIntoTheNextStep() async {
        let model = makeModel()
        model.start()
        clock.advance(by: 8)
        await model.prepare()
        await settle()
        // 2 s of "Warm" left: the beeps are sounding. The wait is those 2 s and 3 s of the next step.
        #expect(audio.schedules.count == 1)
        #expect(abs((gate.waits.first ?? 0) - 5) < 0.000_001)

        clock.advance(by: 5)
        gate.wake()
        await settle()
        #expect(model.state.currentStep?.name == "A")
        #expect(audio.schedules.count == 2)
        #expect(gate.waits.count == 1)
    }

    @Test func aPauseDuringTheWaitCancelsItAndResumeBringsTheVoiceIn() async {
        let model = makeModel()
        model.start()
        clock.advance(by: 0.2)
        await model.prepare()
        await settle()
        #expect(gate.sleeping == 1)

        model.pause()
        clock.advance(by: 10)
        gate.wake()
        await settle()
        #expect(model.state.status == .paused)
        #expect(audio.schedules.count == 1)
        #expect(gate.waits.count == 1)

        model.resume()
        #expect(audio.schedules.count == 2)
        await settle()
        #expect(audio.schedules.count == 2)
    }

    @Test func anInterruptionDuringTheWaitCancelsIt() async {
        let model = makeModel()
        model.start()
        clock.advance(by: 0.2)
        await model.prepare()
        await settle()
        #expect(gate.sleeping == 1)

        audio.onSignal?(.interrupted)
        #expect(model.state.status == .paused)
        clock.advance(by: 10)
        gate.wake()
        await settle()
        #expect(model.state.status == .paused)
        #expect(audio.schedules.count == 1)
        #expect(gate.waits.count == 1)
    }

    @Test func aSkipDuringTheWaitSchedulesOnceAndTheWaitDoesNothingMore() async {
        let model = makeModel()
        model.start()
        clock.advance(by: 0.2)
        await model.prepare()
        await settle()
        #expect(gate.sleeping == 1)

        model.skip()
        #expect(audio.schedules.count == 2)
        clock.advance(by: 5)
        gate.wake()
        await settle()
        #expect(audio.schedules.count == 2)
        #expect(gate.waits.count == 1)
    }

    @Test func leavingDuringTheWaitCancelsIt() async {
        let model = makeModel()
        model.start()
        clock.advance(by: 0.2)
        await model.prepare()
        await settle()
        #expect(gate.sleeping == 1)

        model.leave()
        clock.advance(by: 5)
        gate.wake()
        await settle()
        #expect(audio.schedules.count == 1)
        #expect(audio.calls.last == .end)
    }

    @Test func aWorkoutThatEndsDuringTheWaitIsNotScheduledAgain() async {
        let model = makeModel(Workout(name: "Short", blocks: [.step(WorkoutStep(name: "Only", seconds: 4, kind: .work))]))
        model.start()
        clock.advance(by: 0.2)
        await model.prepare()
        await settle()
        #expect(gate.sleeping == 1)

        clock.advance(by: 30)
        gate.wake()
        await settle()
        #expect(model.state.status == .finished)
        #expect(audio.schedules.count == 1)
        #expect(gate.waits.count == 1)
    }

    @Test func aWorkoutOfShortStepsGetsItsVoiceAfterThreeWaits() async {
        // Six steps of 5 s: with 3 s guarded after each start and 3.1 s before each end, no moment is quiet.
        let short = Workout(name: "Short steps", blocks: (1...6).map {
            .step(WorkoutStep(name: "Step \($0)", seconds: 5, kind: .work))
        })
        let model = makeModel(short)
        model.start()
        clock.advance(by: 0.5)
        await model.prepare()
        await settle()
        #expect(audio.schedules.count == 1)
        // 4.5 s to the end of the step and 3 s into the next.
        #expect(gate.waits.count == 1)
        #expect(abs((gate.waits.last ?? 0) - 7.5) < 0.000_001)

        clock.advance(by: 7.5)
        gate.wake()
        await settle()
        // 3 s into the second step: 2 s left, and again 3 s into the next.
        #expect(audio.schedules.count == 1)
        #expect(gate.waits.count == 2)
        #expect(abs((gate.waits.last ?? 0) - 5) < 0.000_001)

        clock.advance(by: 5)
        gate.wake()
        await settle()
        #expect(audio.schedules.count == 1)
        #expect(gate.waits.count == 3)

        // After the third wait it is scheduled whatever is sounding.
        clock.advance(by: 5)
        gate.wake()
        await settle()
        #expect(audio.schedules.count == 2)
        #expect(gate.waits.count == 3)
        #expect(audio.schedules[1].now == after(18))
        #expect(model.state.status == .running)
    }
}
