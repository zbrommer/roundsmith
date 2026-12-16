# Architecture

Roundsmith has two parts. `Core/` (package `WorkoutCore`) is everything the app knows about workouts and time. `App/` is everything that needs an iPhone: views, storage, audio, haptics. This doc covers `Core/`, the player and the audio layer.

## Core: `WorkoutCore`

Foundation only, Swift 6, value types that are `Sendable` and `Codable`. Tests: `swift test --package-path Core` (Swift Testing, runs on Linux).

| File | Holds |
|---|---|
| `Model.swift` | `Workout`, `WorkoutBlock`, `WorkoutStep`, `RepeatBlock`, `StepKind` and the JSON form |
| `Validation.swift` | `Workout.validate()` |
| `Expansion.swift` | `Workout.expanded()` to `ExpandedWorkout` and `TimedStep` |
| `QuickGenerate.swift` | `Workout.quick(...)` |
| `StarterTemplates.swift` | "Week 1" to "Week 8" and "Easy day", as data |
| `CueText.swift` | the words spoken for a step or an event |
| `Clock.swift` | `WorkoutClock`, `SystemClock`, `AnchoredClock`, `ManualClock` |
| `Cues.swift` | `CueSettings`, `Cue`, `CuePlan`: engine events to cues, and the duck windows |
| `ToneSynth.swift` | the beeps and the finish sound as samples |
| `EngineTypes.swift`, `WorkoutEngine.swift` | the timer engine, its snapshot, state and events |

### Model

- A `Workout` is a name and an ordered list of blocks.
- A `WorkoutBlock` is `.step(WorkoutStep)` or `.repeating(RepeatBlock)`.
- A `WorkoutStep` has a name, a duration in whole seconds, a kind (`warmUp`, `work`, `rest`, `coolDown`) and an optional short tip.
- A `RepeatBlock` is `rounds` rounds of `workSeconds` work then `restSeconds` rest, with a list of `exercises`. Round 1 uses the first name, round 2 the second, and the list wraps. There is no rest after the final round. `restSeconds` 0 means no rest at all. Every rest step is named "Rest".

### JSON form

This is the stable form for saved workouts and for a future import from a file. `WorkoutModel.modelVersion` is 1.

```json
{
  "version": 1,
  "name": "Week 1",
  "blocks": [
    {"type": "step", "name": "March in place", "seconds": 60, "kind": "warmUp", "tip": "Stand tall"},
    {"type": "repeat", "rounds": 6, "workSeconds": 30, "restSeconds": 90, "exercises": ["Fast march", "Chair squat"]}
  ]
}
```

- `type` is `step` or `repeat`; the block's fields sit beside it. `tip` is left out when there is none.
- A missing `version` reads as 1. A version above `modelVersion`, or an unknown `type`, is a decoding error.
- A change to this form raises `modelVersion` and keeps reading the old one.

### Validation and expansion

`validate()` returns a list of `ValidationIssue` (a problem and the block it is in); empty means valid. The builder uses it to refuse a save. It reports: a blank workout, step or exercise name; no blocks; no exercises; a duration or work time of 0 or less; negative rest; a duration above 86,400 s; rounds of 0 or less; rounds above 999.

`expanded()` never fails, so anything can be run. It turns a workout into a flat list of `TimedStep`s, each with its index, block index, round X of Y (inside a repeat block; a rest belongs to the round it follows), start offset, and the total time. With input that validation reports, it does this:

- a step of 0 or fewer seconds is left out; so is a repeat block with 0 or fewer rounds or work seconds;
- rest of 0 or fewer seconds gives no rest steps;
- a blank name becomes the kind's default ("Warm-up", "Work", "Rest", "Cool-down"); names are trimmed;
- durations above 86,400 s and rounds above 999 are cut to those limits.

A workout with nothing left has no steps and a total of 0; the engine finishes it the moment it starts.

### Quick generate and templates

`Workout.quick(name:exercises:workSeconds:restSeconds:rounds:warmUp:coolDown:)` returns the warm-up steps, one repeat block and the cool-down steps. It does not check its input; validate the result.

`StarterTemplates.all` is Week 1 to Week 8 then Easy day. The app copies them into its storage on first launch.

`CueText.spoken(for:)` gives the words for a step: "Go, chair squat" for work, "Easy" for rest, the step's name for warm-up and cool-down. Cue text is derived, never stored.

## The timer engine

`WorkoutEngine` is a value type (a struct), not an actor. Its owner (the player's view model, on the main actor) calls its commands and reads its state. A struct needs no `await`, is tested without concurrency, and its whole state is one `Codable` value that a Watch app or a Live Activity can be handed.

### Time

- The engine reads the time only through its `WorkoutClock`. The app passes `SystemClock`; tests pass `ManualClock`.
- The stored state (`EngineSnapshot`) is the expanded workout, a phase, and an event cursor. The phase is `idle`, `running(endDate:)`, `paused(remaining:)` or `finished`. `endDate` is when the whole workout ends; `remaining` is the seconds of the whole workout left.
- Everything shown is computed from that: position in the workout = total - (end date - now), and the current step is the one that contains the position. Nothing counts ticks.
- `state` (or `state(at:)`) is pure and right at any clock time. After the app was suspended for any length of time, one read gives the right step, or finished.

`EngineState` has the status, the current and next step, round X of Y, the time left in the step and in the workout, and progress from 0 to 1. `stepSecondsLeft` rounds up, so a 30-second step shows 30 at its start and 1 during its last second.

### Commands

Each command catches up to the clock first, then acts, and returns the events that happened. A command that does not apply in the current phase changes nothing and returns no events of its own.

| Command | Does |
|---|---|
| `start()` | idle to running. A workout with no steps finishes at once. |
| `pause()` | running to paused; stores the remaining time. |
| `resume()` | paused to running with a new end date. |
| `skip()` | to the start of the next step; on the last step, finishes. Works running or paused. |
| `back()` | restarts the current step. Pressed within 3 seconds of the step's start (`backWindow`), goes to the start of the previous step. The first step always restarts. Works running or paused; a paused engine stays paused, so pressing back again steps back again. |
| `finish()` | ends the workout from any phase. Finished is final: a new run is a new engine. |
| `advance()` | only catches up, and returns the events that came due. |

### Events

An `EngineEvent` is a time and a kind: `stepStarted(step)`, `countdown(secondsLeft:stepIndex:)` or `workoutFinished`.

- Countdown ticks are due 3, 2 and 1 seconds before the end of every step. A tick that would fall on or before the step's start is left out: a 3-second step has ticks 2 and 1, a 1-second step has none.
- Each event is handed out once. The cursor moves forward only, so a clock that steps backwards repeats nothing. The cursor moves only when events are handed out, so the snapshot is unchanged between events.
- After a long suspension `advance()` returns every event that came due, oldest first, each with the time it was due. A listener drops the ones that are too old to act on.
- `skip()` and `back()` return a `stepStarted` for the step they land on, also while paused. `resume()` returns nothing.
- `upcomingEvents(limit:)` lists the events still to come from now to the end, while running. It is empty in every other phase.

### Restore

`engine.snapshot` is `Codable`. Save it when it changes; after a relaunch build `WorkoutEngine(snapshot:clock:)` and call `advance()`. The snapshot holds the expanded workout, so it does not depend on the saved workout. It is the app's own data, not an import format: it has no version, and a snapshot that does not decode is discarded. Its dates are wall-clock dates, so the app's clock must be the wall clock.

Known limit: the engine trusts its clock. If the phone's wall clock is changed during a workout, an engine on `SystemClock` moves with it. The player therefore runs its engine on `AnchoredClock`: the wall time read once, moved forward by `ContinuousClock`, which keeps counting while the phone sleeps. Changing the date or time zone mid-workout moves nothing. A restore after a relaunch (not built yet) makes a new `AnchoredClock`, so it is right as long as the wall clock was not changed while the app was gone.

### Cues

`CuePlan.cues(for:settings:)` turns engine events into `Cue`s (a time and a sound). A step start is the spoken `CueText`, limited to the step's length; a countdown event is a beep (numbers are not spoken); the finish is the finish tones and, 0.8 s later, "Workout complete". `CueSettings` (voice, beeps, haptics, voice identifier) is the seam for the settings screen: with the voice off a step start is a two-tone beep, with beeps off countdowns and the finish tones give nothing. `CuePlan.duckWindows` groups cues that are close together (the 3-2-1 beeps and the name that follows) into one window during which other audio is turned down. `ToneSynth` computes every non-speech sound; no audio file is bundled.

## The app (`App/Roundsmith/`)

| Folder | Holds |
|---|---|
| `Templates/` | `TemplateListView`: the starter workouts from `StarterTemplates.all`, the entry screen until saved workouts exist |
| `Player/` | `PlayerViewModel`, `PlayerView`, `StepPalette`, and `Feedback.swift` (haptics, screen-awake, `AppServices`) |
| `Audio/` | `CuePlaying` (the protocol), `CueAudioEngine` (session), `CueGraph` (nodes and scheduler), `SpeechRenderer`, `SilentCueAudio` (Debug only) |

### Player view model

`PlayerViewModel` (`@MainActor`, `@Observable`) owns one `WorkoutEngine` on an `AnchoredClock` and talks to three protocols: `CuePlaying`, `HapticPlaying`, `ScreenAwakeControlling`. Its unit tests use fakes and a `ManualClock`.

- **Display tick.** While the scene is active and the workout runs, the view calls `tick()` about ten times a second. `tick()` is `engine.advance()` then a re-read of `engine.state`; it carries no time and counts nothing. No tick runs in the background.
- **Timeline sound is scheduled ahead, never started from events.** After Start, Resume, Skip, Back, a route change, or when the schedule ran out, `reschedule` hands the audio layer the cues for `engine.upcomingEvents(limit: 4000)` in one call. Events that come back from `advance()` only give haptics and move the screen, so catching up after a suspension cannot replay or double a cue.
- **The one immediate cue.** Start, Skip and Back return the step they land on as their last event. Its cue goes into the same `schedule` call as `immediate`, so the reschedule cannot cut it. Skip or Back while paused is silent; Resume then announces the step once.
- **Stale events.** A haptic plays only for an event at most 0.5 s old (`event.at` against the clock) and only while the scene is active.
- **Interruption.** A call, Siri, an alarm or a media-services reset pauses the workout. Nothing resumes by itself; the user presses Resume.
- **Screen awake** is on only while the workout runs with the scene active.
- **Leaving the player** ends the workout (after a confirm while it runs). There is no mini-player and no resume later yet.

### Audio

The session and the engine live in `CueAudioEngine`; only files under `Audio/` name `AVAudioSession` or `AVAudioEngine`.

- **Session**: category `.playback`, always with `.mixWithOthers`, so other apps' audio is never stopped, and cues sound with the ring switch on silent. It is activated at Start and Resume and released (`setActive(false, .notifyOthersOnDeactivation)`) at Pause, at the end, on leaving, and on any audio failure.
- **Ducking**: `.duckOthers` is added to the active session at the start of a duck window and removed at its end. The triggers are completion callbacks of short silent marker buffers on the audio clock, not a timer; a late callback never delays a cue.
- **Background**: `UIBackgroundModes` is `audio` (`App/Roundsmith-Info.plist`, merged with the generated Info.plist keys). While a workout runs, the `AVAudioEngine` keeps running and renders silence between cues; that, with the active session, is what keeps the app alive with the screen locked, and it is the only use of the background mode. Paused or finished, the engine is stopped and the app suspends like any other.
- **Scheduling**: `CueGraph.schedule` stops and restarts three player nodes (tones, voice, markers), plays the immediate cue with no time, and places every other cue at a sample time on the players' own timeline, earlier by the session's output latency. Buffers are shared: one per distinct sound.
- **Release at the end**, three ways: the last cue's callback (`.drained`); a deadline armed with every schedule at the workout's end + 8 s (`.deadline`); and the foreground return. For the first two the view model calls `advance()` itself and ends audio only when the engine is finished; otherwise it schedules what is left.
- **Speech** is rendered ahead of time, when the player opens, with `AVSpeechSynthesizer.write`: one utterance at a time, each converted with `AVAudioConverter` from the voice's own format, then scheduled like a beep. Nothing is spoken live. The voice is the phone's preferred English voice. A phrase that did not render sounds as the step beep, and the player says "Voice unavailable". The player shows the rendering result, e.g. "Voice: 14/14 phrases, 22050 Hz Int16".
- **Route change**: when a device comes or goes and the engine stopped, it is started again and the view model schedules again; cues continue on the new route.
- **Failure** is a visible line on the player ("Sound off: ...") and a log line; the workout runs on without sound.
- **Thread rules.** `AVAudioPlayerNode` raises Objective-C exceptions on misuse, which Swift cannot catch: `play()` is called only when `engine.isRunning`, every buffer comes from one factory in the nodes' format, and a cue due now is scheduled with no time. The app target is main-actor by default, so every closure that AVFoundation calls on its own thread is made in a `nonisolated` function or type and is `@Sendable`; it hops to the main actor and carries a schedule generation, and a callback from an older generation is dropped.
- **Tests**: `CueGraphTests` runs the real graph in offline manual rendering mode and checks where sound starts and where there is silence. CI has no audio device, so nothing in CI proves the session, ducking, the background or the voice; the device check does. UI tests launch with `-RoundsmithSilentAudio`, which exists only in Debug builds.

**On the phone (to be filled in after the first device build):** un-ducking by changing options on the active session: NOT YET CHECKED. A silent engine keeping the app alive for a whole locked workout: NOT YET CHECKED.

### Not built yet

- **Storage** (SwiftData): saves workouts in the JSON form above (or fields that map to it one to one) and saves the engine snapshot of a workout in progress.
- **Builder**: edits a `Workout`, shows `validate()` issues, and uses `Workout.quick` for the quick form.
- **Later** (Watch, Live Activity, history): read the same `EngineState`, `EngineEvent`s and `EngineSnapshot`, which the player did not change.
