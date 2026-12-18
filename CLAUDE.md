# Roundsmith

A native iPhone workout builder: the user enters exercises with timings, the app generates the workout and runs it with a drift-free timer and spoken audio cues. It suits any timed workout (intervals, circuits, HIIT), not one programme. SwiftUI, Swift 6, SwiftData, no third-party dependencies, no accounts, no network. iPhone only.

This file is the index: the rules every change keeps, how work is verified, and where the detail lives. Detail goes in `docs/`, one doc per area. Before changing an area, read its doc; when you change behaviour, update that doc in the same branch.

## App identity
- App Store name: **Roundsmith: Workout Builder**. Subtitle: "Custom interval timer & voice". Name under the icon: **Roundsmith**.
- Bundle ID `com.roundsmith.app`. Free, no in-app purchases. Minimum iOS 18. Repo `zbrommer/roundsmith` (public).
- App Store app id `6848250402` (https://appstoreconnect.apple.com/apps/6848250402/distribution). SKU `roundsmith`.
- The name, subtitle and icon are the brand: a change to any of them is the owner's decision.

## Setup that shapes every task
- The owner works on a Windows PC with no Mac. There is no local Xcode, Simulator or `swift`. Swift is compiled, tested, signed and uploaded only on GitHub Actions; the owner tries builds on an iPhone through TestFlight.
- A step is done when CI is green on it and, when there is something to see or hear, a TestFlight build is up with a short list of what to try.
- Mac runner time is the slow part. Push Swift when a chunk is complete, so each Mac run proves something.

## Docs: read the one that matches your change
| Doc | Read it when you… |
|---|---|
| `docs/architecture.md` | change the workout model, the timer engine, the audio layer, SwiftData storage, or add a screen |
| `docs/ci-and-release.md` | touch `.github/workflows/`, `tools/check.py`, `tools/app_results.py`, the Xcode project, signing, or build a TestFlight upload |

Both exist; keep them true in the branch that changes what they describe.

## Repo map
- `Core/`: Swift package `WorkoutCore`. The workout model (value types), step expansion and the timer engine. Imports Foundation only, so its tests run in seconds on a Linux runner.
- `App/`: the Xcode project and the app target: SwiftUI views, view models, SwiftData storage, audio, haptics. Depends on `Core/`.
- `tools/check.py`: the one check command. `pr-check` runs it on every PR and on main. `tools/app_results.py`: decides whether the Mac job's tests passed. `tools/board.py`: the board tool.
- `.github/workflows/`: `pr-check.yml` (every PR), `ios.yml` (manual: sign and upload to TestFlight).
- `.claude/`: agents (`engineering`, `reviewer`), skills, `agent-rules.md`.
- `store/` (private notes, the board's local copy, App Store text): gitignored, never committed. The repo is public, so nothing private goes in a tracked file, a commit message or a PR.

## Rules every change keeps

### Privacy: nothing collected, nothing sent
- The app makes no network request and collects nothing. The App Store privacy label is "Data Not Collected" and the privacy manifest says the same. Workouts and settings stay in the app's own storage on the phone. Settings are kept in the app's own preferences (UserDefaults), declared in the privacy manifest with reason CA92.1; nothing else uses a required-reason API.
- No networking API, analytics, crash reporter or third-party package enters the app. `tools/check.py` fails on one.
- A feature that would change this (HealthKit, iCloud sync, any account) is the owner's decision before any code.

### Timer and engine
- Time left is computed from a stored end date, never by counting ticks. Pause stores the remaining time; resume sets a new end date.
- `Core/` imports Foundation only: no SwiftUI, UIKit, SwiftData or AVFoundation. The engine reads time through an injected clock, so tests set the time.
- Views read the engine through a view model. Audio, haptics and the screen-awake switch react to engine events; the engine never calls them.

### Saved workouts
- A workout is saved as Core's JSON form in one SwiftData row. `App/Roundsmith/Storage/SchemaV1.swift` is frozen (`tools/check.py` pins its hash): a change to what is stored is a new schema version with a migration stage and a test that opens a store written by the old one.
- No code deletes, moves or replaces the store, and a row that cannot be read is kept and shown. Only the user deletes a workout, one at a time.
- Every store is made in `StoreFactory` with `cloudKitDatabase: .none`; the app has no entitlements.

### Audio
- The `audio` background mode is declared only because spoken cues must play with the screen locked. Nothing else may rely on it, and the App Review note explains it (`ios-release` skill).
- The audio session, the engine, the speech synthesizer and the voices are named only in `App/Roundsmith/Audio/`. The session is active, and the engine runs, only while a workout is running; `tools/check.py` fails on any other background mode or keep-alive API.
- A workout with voice and beeps both switched off in Settings has no cue: it activates no session and runs no engine, so nothing keeps the app alive behind a locked screen.
- The voice sample in Settings is the only live speech. It never uses the app's audio session (`usesApplicationAudioSession = false`); `tools/check.py` holds it to one file and that line.
- Cues duck other audio and never stop it. A change to the audio session, the background mode or cue scheduling is checked on a real phone before it ships.

### Display
- A display bug is fixed by making the thing display correctly, never by removing it.

### Workflow security
- Every `uses:` is pinned to a full commit SHA with a `# vX.Y.Z` comment. Permissions are `contents: read` at the top and widened per job only.
- PR checks run on plain `pull_request` with no secrets. Signing secrets (`APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY`) live only in GitHub and are read only by `ios.yml`.
- `run:` scripts take workflow inputs through step `env:`, never `${{ }}` inline. Every job has `timeout-minutes`.
- Mac workflows that share a concurrency group are started one at a time: GitHub keeps one pending run per group, so a newer one cancels the waiting one.

### Platform and business
- iPhone only. Never create or suggest an Android build or a Play developer account.
- Store and business forms use the owner's legal business details exactly as Dun & Bradstreet has them. Ask the owner for them each time; they stay out of code, docs and public pages.

## How a change is verified
There is no browser QA here. Three layers replace it:
1. **Unit tests** in `Core/` (model, step expansion, timer math, skip and back, background recovery) on every PR.
2. **App build, unit tests and UI tests** on a Mac runner when a PR touches `App/`, `Core/` or `.github/workflows/`: the app compiles, UI tests drive it in the Simulator, and screenshots are uploaded as the artifact `app-test-results` the chief and the reviewer read.
3. **The owner's device check** on TestFlight for what only a phone shows: audio ducking, locked-screen cues, haptics, the screen staying awake. Each build comes with a short numbered list of what to try.

## How work runs
- The main session (the chief) works from the kanban board with the `work-the-board` skill. It does small work itself and hands off what needs its own context to `engineering` (builds in a worktree to a PR) or `reviewer` (one independent read per finished PR).
- Code reaches main through a PR, `pr-check`, the `review-gate` skill and the `merger` skill. TestFlight builds follow `ios-release`. Rules for every agent: `.claude/agent-rules.md`.
- Board: https://claude.ai/artifact/GaP7YP1iCbJ3yiFz59Nki2 (state is JSON inside the page; change it only with `tools/board.py`).
- The Axiom plugin (iOS / Swift skills) is enabled in `.claude/settings.json`. Load the matching `axiom:*` skill before Swift work: `axiom-swiftui`, `axiom-data`, `axiom-media`, `axiom-concurrency`, `axiom-testing`, `axiom-shipping`. Its Xcode and Simulator tools need a Mac and are not used here.
- `../wi_hunting_hours` is the owner's other app. It is a read-only reference for how CI and releases are set up; never write to it.

## Later, not in v1
Apple Watch companion, a Lock Screen Live Activity, a workout history log with a 1-10 effort rating, HealthKit. Keep the engine's state and events usable by these (they would read the same engine); build none of them until the owner asks.
