# Architecture

Roundsmith has two parts. `Core/` (package `WorkoutCore`) is everything the app knows about workouts and time. `App/` is everything that needs an iPhone: views, storage, audio, haptics. This doc covers `Core/` and how the app layers sit on it.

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
| `Clock.swift` | `WorkoutClock`, `SystemClock`, `ManualClock` |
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

Known limit: the engine trusts its clock. If the phone's wall clock is changed during a workout, the workout moves with it: forwards skips ahead, backwards rewinds the display without repeating cues. Guarding against that belongs in the app's clock (anchor the wall time to a monotonic reading), not in the engine.

## How the app sits on Core

Not built yet; this is the intended shape.

- **Player view model** (`@MainActor`, `@Observable`): owns one `WorkoutEngine`. A display timer calls `advance()` and republishes `state`; the timer only triggers a read, it carries no time. When the app returns to the foreground it calls `advance()` once and is caught up.
- **Audio, haptics, screen-awake**: sit behind small protocols and react to the events the view model gets from the engine. The engine never calls them. For cues with the phone locked, the audio layer schedules ahead from `upcomingEvents()` and schedules again after `resume()`, `skip()` and `back()`; it clears its schedule on `pause()` and `finish()`. Words come from `CueText`.
- **Storage** (SwiftData): saves workouts in the JSON form above (or fields that map to it one to one) and saves the engine snapshot of a workout in progress.
- **Builder**: edits a `Workout`, shows `validate()` issues, and uses `Workout.quick` for the quick form.
- **Later** (Watch, Live Activity, history): read the same `EngineState`, `EngineEvent`s and `EngineSnapshot`.
