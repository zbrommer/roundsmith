# Architecture

Roundsmith has two parts. `Core/` (package `WorkoutCore`) is everything the app knows about workouts and time. `App/` is everything that needs an iPhone: views, storage, audio, haptics. This doc covers `Core/`, saved workouts, the list and quick generate, the builder, the player, settings and the audio layer.

## Core: `WorkoutCore`

Foundation only, Swift 6, value types that are `Sendable` and `Codable`. Tests: `swift test --package-path Core` (Swift Testing, runs on Linux).

| File | Holds |
|---|---|
| `Model.swift` | `Workout`, `WorkoutBlock`, `WorkoutStep`, `RepeatBlock`, `StepKind` and the JSON form |
| `Validation.swift` | `Workout.validate()` |
| `Expansion.swift` | `Workout.expanded()` to `ExpandedWorkout` and `TimedStep` |
| `QuickGenerate.swift` | `Workout.quick(...)` |
| `QuickForm.swift` | the quick generate form as filled in (`QuickForm`), whether it holds anything a new form does not (`hasEntries`), and the sentence for each validation problem |
| `ExerciseList.swift` | the exercise rows of a form (`ExerciseList`): add, delete, move, and what Return and a paste of several lines do |
| `Wheels.swift` | what the time wheels and the rounds wheel offer and say (`TimeWheel`, `RoundsWheel`) |
| `WorkoutJSON.swift` | the saved bytes of a workout: write, read, and read only the version |
| `WorkoutDraft.swift` | a workout while it is built or edited (`WorkoutDraft`: blocks with an identity each, the sentences per block, a delete that can be put back) and the two editor forms (`StepForm`, `RepeatForm`) |
| `ListOrder.swift` | `moving(fromOffsets:toOffset:)`, one place up or down, the name of a copy, `stepCount` |
| `StarterTemplates.swift` | "Week 1" to "Week 8" and "Easy day", as data |
| `CueText.swift` | the words spoken for a step or an event |
| `Clock.swift` | `WorkoutClock`, `SystemClock`, `AnchoredClock`, `ManualClock` |
| `Cues.swift` | `CueSettings`, `Cue`, `CuePlan`: engine events to cues, the duck windows, and the wait for a moment when no cue is sounding |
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
- `WorkoutJSON.data(for:)` writes it with sorted keys, so one workout always gives the same bytes. `WorkoutJSON.version(in:)` reads only the `version` (1 when missing, nil when the bytes are not a JSON object). Core's tests hold the version 1 bytes of a workout with every block type (`frozenVersion1JSON`); every later model version must still read them.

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

`QuickForm` is the quick generate form as the user filled it in. Times are whole seconds (work, rest, warm-up, cool-down); 0 means none for the rest, the warm-up and the cool-down, and a warm-up or cool-down above 0 adds one step, named "Warm-up" or "Cool-down". `rounds` is a number, or `nil` for one round per exercise. `form.workout` goes through `Workout.quick`, `form.issues` is `validate()` on it, and `form.messages` are the sentences (`ValidationIssue.message`), each once.

`ExerciseList` is the exercises of a form, one row each with an identity of its own, so rows can be dragged and deleted while one is typed into. There is always at least one row; empty rows are left out of `names`. `breakLines(in:)` is what Return and a paste do: Return goes to a new row below (to the row below when that one is empty already), Return on the empty last row closes the keyboard, and several lines pasted into one row become a row each (the keyboard stays in the row pasted into).

`TimeWheel` and `RoundsWheel` say what the wheels offer. A time is minutes 0 to 59 and seconds 0 to 59. The rounds wheel starts with "One per exercise", then 1 to 99. The model allows more (24 hours, 999 rounds): a stored value outside the wheels is one more entry at the end of its wheel, so it is shown as it is, and because a form holds seconds and rounds as numbers it stays what it was until that wheel is turned. Once turned away from, the entry stays on the wheel while the row is on screen, so the wheel can be turned back. A new time of an hour or more, or more than 99 rounds, cannot be set in the app.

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

`CuePlan.cues(for:settings:)` turns engine events into `Cue`s (a time and a sound). A step start is the spoken `CueText`, limited to the step's length; a countdown event is a beep (numbers are not spoken); the finish is the finish tones and, 0.8 s later, "Workout complete". `CueSettings` (voice, beeps, haptics, voice identifier) is what the settings screen edits: with the voice off a step start is a two-tone beep, with beeps off countdowns and the finish tones give nothing. With both off there is no cue at all and `hasSound` is false; the player then starts no audio (see Player view model). `CuePlan.duckWindows` groups cues that are close together (the 3-2-1 beeps and the name that follows) into one window during which other audio is turned down. `ToneSynth` computes every non-speech sound; no audio file is bundled.

`CuePlan.waitForQuiet(elapsed:remaining:startGuard:endGuard:)` answers one question for the player: from this moment in a step, how long until no cue is sounding? A cue may sound for `startGuard` seconds after a step began (its name) and during the last `endGuard` seconds (the countdown beeps and the next step's cue). It returns 0 when the moment is quiet. When this step has no quiet moment left (or none at all: a step shorter than the two guards together), it returns the time to the step's end plus `startGuard`, and the caller asks again then.

## The app (`App/Roundsmith/`)

| Folder | Holds |
|---|---|
| `Storage/` | the SwiftData schema, the migration plan, `StoreFactory`, `SwiftDataWorkoutStore`, and `WorkoutStoring` with the value type `StoredWorkout` |
| `Workouts/` | `WorkoutListView` (the entry screen) and `QuickGenerateView`, with their view models; `StoreErrorView`; `FormParts.swift` (the wheels, the tiles that open them, the exercise rows and the problem label every form uses) |
| `Settings/` | `SettingsView`, `SettingsViewModel`, `SettingsStoring` (where the settings are kept), `SettingsStore` (the app's own preferences; the only file that names `UserDefaults`) and `MemorySettingsStore` (Debug only, for tests) |
| `Builder/` | `BuilderView` and `BuilderViewModel` (a workout made or edited step by step), `BlockEditors.swift` (the step editor and the repeat block editor) |
| `Design/` | what screens share: `Theme` (the colours around the player, light and dark), `BigNumber` (figures as large as their space), `BlockButtonStyle`, `WorkoutStrip`, `Parts.swift` (button labels, headings, fields, the live total, the pinned bar) |
| `Player/` | `PlayerViewModel`, `PlayerView`, `StepPalette` (the app's colours), and `Feedback.swift` (haptics, screen-awake, `AppServices`) |
| `Audio/` | `CuePlaying` (the protocol), `CueAudioEngine` (session), `CueGraph` (nodes and scheduler), `SpeechRenderer`, `VoiceCatalog` (the phone's voices, and `VoiceResolver`, which decides which one speaks), `VoicePreview` (the sample in Settings), `SilentCueAudio` (Debug only) |

### Storage: saved workouts

Workouts are saved with SwiftData, on the phone only. `RoundsmithApp` opens the store through `StoreFactory.openForLaunch()` before any view exists; the result is the list, or `StoreErrorView`.

**Schema version 1** (`Storage/SchemaV1.swift`, `RoundsmithSchemaV1`):

| Model | Properties |
|---|---|
| `SavedWorkout` | `id` (UUID), `name`, `sortOrder`, `createdAt`, `updatedAt`, `payload` (the workout's JSON form, as `WorkoutJSON` writes it), `payloadVersion` (`WorkoutModel.modelVersion` at the save) |
| `StoreInfo` | `seedVersion`, `seededAt`; one row, the seed marker |

- One row per workout, with the Core `Workout` as its JSON bytes. Core stays the only description of a workout; nothing is stored about blocks or steps outside the payload. `name` is a copy of the workout's name, rewritten on every save, and is what a row shows when its payload cannot be read. `name`, `sortOrder`, `payloadVersion` and `seedVersion` have default values; the other properties are set by each model's `init`.
- **Two kinds of change.** When the workout's shape changes, Core raises `modelVersion` and keeps reading version 1: a stored row is untouched until the user saves that workout, so there is no SwiftData migration and nothing is rewritten at launch. When a row's shape changes, add `SchemaV2.swift`, a stage in `RoundsmithMigrationPlan` and a test that opens a store written by version 1. The container is always opened through the plan, so every store is a versioned one from the first build.
- **`SchemaV1.swift` is frozen.** `tools/check.py` pins the SHA-256 of its text. No store file can be committed (the project has no binary fixtures and a store is a set of SQLite files), so the proof that a later build opens a version 1 store is a test that writes one from the types in that file and reopens it through the plan (`StoreFactoryTests`, which today reopens version 1 as version 1). That test only means something while the file still describes what phones hold; the pin is what keeps it so. The models, the schema enum and the plan are `nonisolated` (the app target is main-actor by default and SwiftData's protocols cannot be met by a main-actor type).
- **A row that cannot be read is never dropped.** `StoredWorkout.content` is `.workout` or `.unreadable`: `.newerVersion(n)` when `payloadVersion` or the payload's own `version` is above `modelVersion`, `.damaged` otherwise. The row stays in the list under its name with a sentence saying which, keeps its place, cannot be started or copied, and its bytes are never rewritten (`update` and `duplicate` throw). Only the user's confirmed Delete removes it; for a newer-version row the confirmation says that updating the app would open it.
- **A store that does not open, or cannot be seeded,** gives `StoreErrorView` ("Your workouts could not be opened" or "Roundsmith could not set up your workouts") with the error text. Nothing deletes, moves or replaces the file, and there is no fallback to a store in memory. "Try again" on that screen opens the store once more (`AppRoot.retry()`), which changes nothing on disk; the same retry runs each time the app comes to the front while the error screen is up (the first try may have run before the phone was first unlocked). `tools/check.py` refuses the calls that wipe a store (`deleteAllData`, `erase`, `delete(model:`) everywhere and the file calls that could remove, move or overwrite the file (`removeItem`, `moveItem`, `replaceItem…`, `write(to:`) in the app's own code.
- **Writes.** One `ModelContext` (the container's `mainContext`, autosave off), on the main actor. Every change ends in one save; a failed save rolls the context back and throws `WorkoutStoreError.saveFailed`, so memory matches disk. The save is a closure the store is given (`context.save` by default), which is how tests make it fail.
- **Order.** `all()` sorts by `sortOrder`, then `createdAt`, then the id's string, so the order is fixed even if two rows share a sort order. Every add, duplicate, delete and move numbers the rows 0, 1, 2 from that order in the same save. New workouts go to the top; a copy goes directly below its original, named "<name> copy" (then "copy 2").
- **Local only.** `StoreFactory` is the only file that names a container or a configuration, and every configuration says `cloudKitDatabase: .none`; tests get their containers from it too. The app has no entitlements, which is what rules iCloud out; the explicit `.none` is the second lock. The file is `Application Support/Roundsmith.store` (a unit test pins the name: a build that looked elsewhere would show an empty list). It keeps iOS's default file-protection class; complete protection would cut the app off from the store while the phone is locked during a workout. The store is part of the user's own device backup, which is what brings workouts back on a new phone.

**Seeding** (`seedIfNeeded`, run inside `StoreFactory.open`, synchronously, before the store reaches a view model):

| The store has | Seeding does |
|---|---|
| a marker row | nothing, whatever the list holds: a starter the user deleted stays deleted |
| no marker, no workouts | writes the nine starters (fresh ids) and the marker in one save |
| no marker, some workouts | writes only the marker |
| a marker that cannot be read (the fetch throws) | throws: the app shows the set-up screen. An error is never read as "no marker" |

A failed seed save rolls back and shows the set-up screen; the next launch tries again. Deleting the app deletes the store and the marker, so a fresh install seeds again. "Add the starter workouts" on the empty list (`addStarters()`) is the user's own act: it adds the nine at the top again and writes the marker when there is none.

Debug builds accept two launch arguments for UI tests, both giving a store in memory: `-RoundsmithMemoryStore` (seeded) and `-RoundsmithEmptyStore` (marked as seeded, no workouts). Either also keeps the settings in memory (see Settings). A Release build ignores them.

Three more Debug-only arguments stage an error state so a UI test can drive and photograph its screen (`App/Roundsmith/Workouts/UITestStates.swift`, compiled only `#if DEBUG`): `-RoundsmithStoreError` (the launch ends on the store error screen), `-RoundsmithUnreadableList` (the first read of the list fails; "Try again" reads it) and `-RoundsmithUnreadableRows` (two rows that cannot be read, one damaged and one from a newer version, at the top of the list). They are staged in front of the views, in `AppRoot` and in a `WorkoutStoring` wrapper around the real store; nothing is written into the store and the storage code does not know about them.

`-RoundsmithDark` (same file, Debug only) turns the app's windows dark, for the dark screenshots. `testTheScreensInDark` measures the picture to be sure. It does not turn the phone itself dark: on the CI Simulator that was dropped after a run of other tests.

### Workout list and quick generate

View models hold `StoredWorkout` values from `any WorkoutStoring` and read the list again after every change; no view sees a SwiftData object. A change that fails sets `errorMessage` (an alert) and leaves the list as it was. A list that cannot be read sets `loadError`: the screen then says "Your workouts could not be read" with "Try again", never "No workouts yet", and Quick generate is off until it reads again.

- **List.** A row shows the name, what the rounds are ("6 rounds, 30 s work, 90 s rest"; a workout that is not one repeat block says how many steps it has), the total and the workout as a strip to scale. Tapping it anywhere but on its "…" opens the player. The row's "…" menu has Edit workout, Duplicate, Move up, Move down and Delete (a row that cannot be read has no Edit and no Duplicate); swiping gives Delete and Duplicate; the Edit button gives drag handles. Delete always asks first. The menu lies on top of the row's corner, so it and the row are separate tap targets. "New workout", pinned at the bottom, is a menu: Step by step (the builder) and Quick generate; it is not there while the list cannot be read. The button at the top right opens Settings. An empty list offers Quick generate, "Step by step" and "Add starters".
- **Quick generate** (a sheet). `QuickGenerateViewModel` holds a `QuickForm`. The total with its strip (VoiceOver: "8 rounds · 9:30 total"), the problems and the two buttons sit in a bar pinned to the bottom. Problems are shown only after a save was refused, then follow the form. **Save** adds the workout at the top of the list; **Save and start** also opens the player once the sheet has gone. **Edit steps** in the navigation bar saves nothing: it closes the sheet and opens the builder with the workout as typed, as unsaved work. A form ends once, by a save or by this hand-over; after either its buttons are off. A form saves once: a second press while the sheet closes adds nothing. **Cancel** closes at once while the form says nothing a new form does not (`QuickForm.hasEntries`; an added row that is still empty is not an entry). Once something is entered, Cancel asks in the builder's alert ("Discard changes" / "Keep editing") and the sheet cannot be swiped down.
- **Form parts** (`FormParts.swift`, the same in the quick form and the builder's editors).
  - **Times and rounds are wheels; there is no number pad.** Work, Rest and Rounds are tiles side by side (`WheelTiles`), one under the other at the accessibility text sizes. A tile shows its value ("1:30", or "No rest" / "None" for 0); a tap opens its wheels, minutes and seconds, in a row of its own directly below the tiles, and a second tap closes it. Rounds have one wheel. The wheel opens in the form and not in a sheet: the form and the live total stay in view, and the quick form (a sheet itself) does not stack a second sheet. One wheel is open at a time, an open wheel closes when a field takes the keyboard, and the keyboard closes when a wheel opens. The form scrolls an opened wheel into view (`WheelForm`). `WheelPicker` is one `UIPickerView` with a component per wheel, so two wheels share the row without their touch areas reaching into each other.
  - **Exercises are rows** (`ExerciseRows` over `ExerciseList`): the name, a delete button, a drag handle (these forms are always in edit mode, which is what shows the handles), and an "Add exercise" button. A name field grows to more lines for a long name; Return and pasted lines follow `ExerciseList.breakLines`. The keyboard is given to a new row a moment after it is added, when the row is on screen.
  - **The keyboard is closed by Return and by dragging the form** (`scrollDismissesKeyboard(.immediately)`). No bar holds a Done button: next to Save it was mistaken for Save. Only text keyboards are left, and they have a Return key.
  - The pinned bar sits on top of the keyboard and the form scrolls the focused field into the room above it.

**On the phone** (the owner's iPhone, build 0.3.0 (31), 2026-12-17): the field being typed into stays visible with the keyboard up; Duplicate works; order and deletes survive a force-quit; the empty state and "Add the starter workouts" work. That build set times and rounds in number fields, and typing over a prefilled 30 worked there; those fields were replaced by the wheels and the exercise rows described above. Not yet checked on a phone: the wheels, the exercise rows (typing, Return, drag to reorder), closing the keyboard by Return and by dragging, the undo bar in the builder, and the quick form's Cancel question.

### Builder

A full-screen cover with its own navigation stack, the same screen for a new workout, an edit of any saved workout (starters and generated ones included) and the hand-over from the quick form.

- **Draft.** `BuilderViewModel` holds a `WorkoutDraft` (WorkoutCore): the name and the blocks, each with an identity of its own so equal blocks can be told apart when rows move. Nothing reaches the store until **Save**, which adds one row (new, or from the quick form) or updates the row being edited, in one store call; a workout saves once. A store error is an alert and the draft stays as typed. **Cancel** closes at once when nothing changed and asks "Discard changes?" when something did, in an alert that shows both answers ("Discard changes", "Keep editing"; a confirmation dialog was drawn as a popover with only the first); a workout that came from the quick form counts as unsaved from the first moment. A draft does not survive the app being killed.
- **Blocks.** A row shows a step as a tile with its time on the kind's colour, its name and its kind in words, and a repeat block as a tile with its rounds ("4×", orange over mint), its exercises and "30 s work, 15 s rest, 2:45 in all". VoiceOver reads the full sentence. A tap opens the block's editor; the row's "…" menu has Edit step (Edit repeat block for a repeat block), Duplicate (directly below), Move up, Move down and, in a section of its own, Delete; swiping deletes; "Reorder" switches on drag handles. "Add step" and "Add repeat block" add a block at the end (30 s of work; one round of 30 s work and 30 s rest with no exercise yet) and open its editor.
- **Undo for a delete.** Deleting a block does not ask. A bar above the total then says what went ("Deleted “March in place”", "Deleted repeat block") with an **Undo** button, which puts the block back in its place with the identity it had (`WorkoutDraft.delete` returns a `Removal`; `restore` takes it). One level: the last delete. The bar stays until the blocks change again (a rename of the workout does not count), the workout is saved or the builder closes; no timer takes it away. VoiceOver is told what was deleted and where Undo is.
- **Editors** (`StepEditorView`, `RepeatEditorView`, pushed on the builder's stack) hold a `StepForm` or `RepeatForm` and write the block into the draft on every change; going back keeps it. A step has its time on its colour at the top (lower while the keyboard is up), wheels that are always open, a kind (four buttons, the chosen one with a checkmark), a name and an optional tip. An empty name means the kind's own name ("Warm-up", "Work", "Rest", "Cool-down"), shown as the placeholder; it follows the kind until a name is typed. A repeat block has rounds, work and rest times (wheels) and one row per exercise; empty rows are left out. "One per exercise" on the rounds wheel means one round per exercise; a block whose rounds equal its number of exercises (a new one included) opens on it and goes on following the exercises, any other block opens with its rounds as they are.
- **Validation** is `Workout.validate()` and nothing else. Save is always enabled. With something wrong it saves nothing and switches the sentences on: under the name for the workout, on each block's row and in its editor for that block, and "Fix 2 problems to save" by the button. From then on they follow the draft. A new workout does not open with complaints.
- By Save are the number of steps, the total and the strip, live from the expanded draft (VoiceOver: "Total 24:30 · 31 steps").

### Player view model

`PlayerViewModel` (`@MainActor`, `@Observable`) owns one `WorkoutEngine` on an `AnchoredClock` and talks to three protocols: `CuePlaying`, `HapticPlaying`, `ScreenAwakeControlling`. Its unit tests use fakes and a `ManualClock`.

- **Settings.** The list hands each player the `CueSettings` as they are when it opens (`services.settings.load()`), and the player keeps them for its whole run. Settings can be reached from the list only, and the player covers the list, so nothing changes mid-workout.
- **A run without sound.** With voice and beeps both off (`hasSound` false) the view model never calls `prepare`, `begin` or `schedule` on the audio layer: no session is activated, the engine never runs, and nothing keeps the app alive in the background. Start is ready at once. The workout keeps its place by the clock, so with the screen locked the app is suspended like any other and gives no cue; one tick on return shows the right step or the finish. A call does not pause it (there is no session to interrupt). The screen says "Sound is off in Settings" in place of the sound line, and shows nothing of the audio layer's status, which belongs to whichever run last used it. Haptics and the screen-awake switch work as in any run.
- **A voice that is ready after Start.** Start is offered after 2 s even when the voice is still rendering; the first step is then marked by the stand-in beep, not its name. When the voice arrives, the schedule has to be made again to bring the names in, and making it stops whatever is sounding. So the view model waits for a quiet moment first (`CuePlan.waitForQuiet`, with 3 s guarded after a step's start, or the step's length when that is shorter), then asks again, at most three times; after the third wait it schedules regardless, so a workout of very short steps still gets its voice. The wait only picks the moment: cue times come from the engine and the audio clock as always. Pause, an interruption, the finish, leaving and any other reschedule cancel it (each of those brings the voice in itself or needs none). The sleep is a closure the view model is given, so tests wake it themselves.

- **Display tick.** While the scene is active and the workout runs, the view calls `tick()` about ten times a second. `tick()` is `engine.advance()` then a re-read of `engine.state`; it carries no time and counts nothing. No tick runs in the background.
- **Timeline sound is scheduled ahead, never started from events.** After Start, Resume, Skip, Back, a route change, or when the schedule ran out, `reschedule` hands the audio layer the cues for `engine.upcomingEvents(limit: 4000)` in one call. Events that come back from `advance()` only give haptics and move the screen, so catching up after a suspension cannot replay or double a cue.
- **The one immediate cue.** Start, Skip and Back return the step they land on as their last event. Its cue goes into the same `schedule` call as `immediate`, so the reschedule cannot cut it. Skip or Back while paused is silent; Resume then announces the step once.
- **Stale events.** A haptic plays only for an event at most 0.5 s old (`event.at` against the clock) and only while the scene is active.
- **Interruption.** A call, Siri, an alarm or a media-services reset pauses the workout. Nothing resumes by itself; the user presses Resume.
- **Screen awake** is on only while the workout runs with the scene active.
- **Leaving the player** ends the workout (after a confirm while it runs: an alert, "End workout" / "Keep going", so both answers are on screen). There is no mini-player and no resume later yet.

### Player screen

- **Three screens in one cover.** Before Start (`PlayerReadyView`): the workout's name, its total, its strip and its outline (`ExpandedWorkout.outline` in Core: a run of single steps of one kind, or a repeat block, per line). A line that sums up more than one step, and every repeat block, opens on a tap (`PlanPart.steps`, `PlanPartSteps`): each round with its number, exercise and time and the rest after it, or each step with its time. While it runs or is paused (`PlayerRunningView`): one step at a time. At the end (`PlayerFinishedView`). `PlayerView` holds them in a `ZStack`, never a `Group`: its `onDisappear` ends the workout and must not fire when one screen replaces another. A workout ended early shows a plain dark ground while the cover closes, never "Done".
- **Read from across a room.** The countdown (`BigNumber`) is as large as the room allows: the size is worked out from the font's own measurements (`FigureFont`), not by shrinking. In the last minute it is the seconds alone ("45"), sized as two digits so it keeps one size down to 1. The narrow system font has no equal-width digits, so each digit of the countdown stands in a cell as wide as the widest one and nothing shifts sideways. The step's bright colour stands as high as the time left (`StepLevel`) and sinks over its pale colour. It is drawn 30 times a second from `stepFraction()`, which asks the engine for the state at that moment; it is a picture of the clock, not an animation, and nothing counts. When a step has just ended and the next tick has not shown the new one, the level is empty. Paused is a dark screen with the countdown in the step's colour.
- **Nothing is cut off**, in portrait or landscape, at any text size. The countdown takes the room the words leave (at least 150 points high in portrait; in landscape it has the left half). Every other line wraps and takes the height it needs. The words are drawn at the size the phone asks for when that fits; otherwise at the largest of two smaller limits that does (`xxxLarge`, then `large`); only when even that does not fit do they scroll (in portrait, under a countdown of 130 points). The countdown and the controls never scroll. On the start and finish screens the words scroll and the buttons stay.
- **Colours** are in `StepPalette`: a bright and a pale colour per kind, and the icon's charcoal as the ink on both. The kind's word is always shown with its colour; a step that is called by its kind ("Rest") shows the word once, as its name. `PaletteContrastTests` computes the contrast of ink on every bright and pale colour (at least 4.5 to 1) and of the paused screen. The status bar follows the ground: dark while running, white when paused or finished.
- **The strip** (`WorkoutStrip`, laid out by `StripLayout` in Core) shows every step of a workout to scale: in the step colours before Start and at the end, in one ink with the current step marked while it runs.
- **The sound line** is one of: "Sound is off in Settings", the audio layer's problem ("Sound off: ..."), or "Voice unavailable: beeps mark each step". A second line says when the voice chosen in Settings is no longer on the phone. How the voice rendered ("Voice: 18/18 phrases, 22050 Hz Float32") is shown in Debug builds only; the log has it in every build.

### Settings

A sheet from the button at the top right of the workout list. `SettingsViewModel` holds a `CueSettings` and writes it to `SettingsStoring` on every change; there is no Save button. The screen says "Changes apply to the next workout you start."

- **During a workout**: Voice (step names and the finish line), Beeps (the last three seconds and the finish) and Haptics, each with a line saying what it does. With Voice or Beeps off a further line says what a workout will sound like then; with both off it says the workout is silent and that nothing can cue the user while the screen is locked.
- **Haptics**: switching it on gives one tap.
- **Voice** (off while Voice is off): "Automatic" (the phone's preferred English voice; nothing is stored for it), then the phone's voices in sections by language, English first, then the phone's own languages in their order. Sound-effect voices and Personal Voice are left out; the app never asks for Personal Voice. "Play sample" speaks "Go, chair squat" with the chosen voice.
- **A chosen voice that is gone** (deleted in the phone's Settings, or a backup restored to another phone) is found by asking for it by its identifier, not by its absence from the list. The screen then shows a selected row "Voice no longer on this phone", the workout speaks with the Automatic voice and its player says so. The stored choice is kept: the voice may be downloaded again.
- **A chosen voice the list leaves out** (its language is no longer one of the phone's, or it is a sound-effect voice) still speaks, so the screen shows it as its own selected row above Automatic ("Chosen earlier, not in the lists below"), and the voice that will speak is always the one marked.
- **Where settings are kept.** `SettingsStore`, in the app's own preferences (`UserDefaults.standard`, which only this app reads), so a setting lasts after the app is closed. Four keys, one per setting: `settings.voice`, `settings.beeps`, `settings.haptics` and `settings.voiceIdentifier`. They never change name: a build that reads other keys loses what the user chose. An absent key is the default (on, on, on, Automatic), so a fresh install is never silent; the switches are read as objects (`object(forKey:) as? Bool`), not with `bool(forKey:)`, which reads an absent key as off. A key of the wrong type reads as its default and writes one log line; the others are unaffected. Automatic is stored as no key. Nothing is cached: `load()` reads the keys each time. The privacy manifest declares this use (`NSPrivacyAccessedAPICategoryUserDefaults`, reason CA92.1), and `tools/check.py` allows `UserDefaults` in this file and its test only, with the defaults property `private` and no other domain (`suiteName`). The values are in the phone's own backup, as the workouts are.
- **In tests.** A Debug build started with `-RoundsmithMemoryStore` or `-RoundsmithEmptyStore` (every UI test) gets `MemorySettingsStore`, so no UI test reads what another wrote to the Simulator's preferences (`AppServices.makeSettings`). A Release build has no `MemorySettingsStore` and always uses `SettingsStore`. `SettingsStoreTests` runs the store against a throwaway preferences domain that each test removes when it ends.
- UI tests use the same in-memory store, and a sample that says nothing (`SilentVoicePreview`, Debug only, with `-RoundsmithSilentAudio`).

### Audio

The session and the engine live in `CueAudioEngine`; only files under `Audio/` name `AVAudioSession` or `AVAudioEngine`.

- **Session**: category `.playback`, always with `.mixWithOthers`, so other apps' audio is never stopped, and cues sound with the ring switch on silent. It is activated at Start and Resume and released (`setActive(false, .notifyOthersOnDeactivation)`) at Pause, at the end, on leaving, and on any audio failure.
- **Ducking**: `.duckOthers` is added to the active session at the start of a duck window and removed at its end. The triggers are completion callbacks of short silent marker buffers on the audio clock, not a timer; a late callback never delays a cue.
- **Background**: `UIBackgroundModes` is `audio` (`App/Roundsmith-Info.plist`, merged with the generated Info.plist keys). While a workout runs, the `AVAudioEngine` keeps running and renders silence between cues; that, with the active session, is what keeps the app alive with the screen locked, and it is the only use of the background mode. Paused or finished, the engine is stopped and the app suspends like any other.
- **Scheduling**: `CueGraph.schedule` stops and restarts three player nodes (tones, voice, markers), plays the immediate cue with no time, and places every other cue at a sample time on the players' own timeline, earlier by the session's output latency. Buffers are shared: one per distinct sound.
- **Release at the end**, three ways: the last cue's callback (`.drained`); a deadline armed with every schedule at the workout's end + 8 s (`.deadline`); and the foreground return. For the first two the view model calls `advance()` itself and ends audio only when the engine is finished; otherwise it schedules what is left.
- **Speech** is rendered ahead of time, when the player opens, with `AVSpeechSynthesizer.write`: one utterance at a time, each converted with `AVAudioConverter` from the voice's own format, then scheduled like a beep. Nothing in a workout is spoken live. A phrase that did not render sounds as the step beep, and the player says "Voice unavailable". A Debug build's player shows the rendering result, e.g. "Voice: 14/14 phrases, 22050 Hz Int16"; a Release build does not.
- **Which voice.** `VoiceResolver.resolve` decides, for the renderer and for the sample alike: the voice chosen in Settings when the phone has it, otherwise the phone's preferred English voice (and it says that the chosen one is missing). The layer remembers which voice spoke the samples it holds, by the identifier of the voice actually used. Every player open renders again; samples of the same voice stay in use until the new ones replace them, samples of another voice are dropped before rendering starts, so a Start before the voice is ready can never speak in the old voice.
- **The sample in Settings** (`VoicePreview`) is the one thing the app speaks live. Its synthesizer has `usesApplicationAudioSession = false`: the system speaks it in a session of its own and mixes it with other audio itself. The app's session is not configured or activated and the engine is not started, so the session stays active only while a workout runs. The sample stops when another starts, when Settings closes and when the app is no longer active; the stop is always sent, not only while the synthesizer says it is speaking (it does not yet, just after `speak`). `tools/check.py` allows `speak(` in that file only and requires the line.
- **Route change**: when a device comes or goes and the engine stopped, it is started again and the view model schedules again; cues continue on the new route.
- **Failure** is a visible line on the player ("Sound off: ...") and a log line; the workout runs on without sound.
- **Thread rules.** `AVAudioPlayerNode` raises Objective-C exceptions on misuse, which Swift cannot catch: `play()` is called only when `engine.isRunning`, every buffer comes from one factory in the nodes' format, and a cue due now is scheduled with no time. The app target is main-actor by default, so every closure that AVFoundation calls on its own thread is made in a `nonisolated` function or type and is `@Sendable`; it hops to the main actor and carries a schedule generation, and a callback from an older generation is dropped.
- **Tests**: `CueGraphTests` runs the real graph in offline manual rendering mode and checks where sound starts and where there is silence. CI has no audio device, so nothing in CI proves the session, ducking, the background or the voice; the device check does. UI tests launch with `-RoundsmithSilentAudio`, which exists only in Debug builds.

**On the phone** (the owner's iPhone, build 0.2.0 (22), 2026-12-16): music is ducked during cues and not stopped; cues arrive with the screen locked; the voice rendered 18/18 phrases at 22050 Hz Float32 and the names are clear. Not yet confirmed: music returning to full volume between cues, and a whole locked workout of 10 minutes or more. Not yet checked on a phone, and nothing in CI can show them: each settings switch, settings kept after the app is force-quit, a chosen voice in a workout, the sample (that it dips other audio and does not stop it, and whether it sounds with the ring switch on silent), and a silent workout through a locked screen.

### Not built yet

- **Keeping a draft** when the app is killed while the builder is open, per-exercise durations inside a repeat block (a model change).
- **A workout in progress surviving a relaunch**: saving the engine snapshot. It needs a new model, so a new schema version.
- **Later** (Watch, Live Activity, history): read the same `EngineState`, `EngineEvent`s and `EngineSnapshot`, which the player did not change.
