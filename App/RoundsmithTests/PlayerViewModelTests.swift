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

    func prepare(phrases: [String], settings: CueSettings) async { prepared = phrases }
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
        return PlayerViewModel(workout: workout ?? sample, clock: clock, audio: audio, haptics: haptics,
                               screen: screen, settings: settings)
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
}
