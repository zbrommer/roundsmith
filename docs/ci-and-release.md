# CI and release

Read this when you touch `.github/workflows/`, `tools/check.py`, `tools/app_results.py`, the Xcode project, signing, or build a TestFlight upload. Nothing here compiles on the owner's PC: GitHub Actions is the compiler, the test runner and the signer.

## The check: `python tools/check.py`

One command, Python standard library only. It runs four things in order; the Swift tests run only when everything before them passes:

1. **Repo rules** (`RULES` in the file). Each rule reads the repo and lists its failures with file and line.
2. **Self-test.** Every rule has mutants: the same files with one thing broken (a tag instead of a SHA, `import SwiftUI` in `Core/`, tracking switched on in the privacy manifest). A mutant its rule does not catch fails the run, and so does a mutant that can no longer be built. When you add a rule, add the mutants that prove it can fail. A rule can also have allowed variants (`ALLOWED`): repos it must still pass, such as the `audio` background mode in each of its two forms. A refused variant fails the run.
3. **App-result cases.** `tools/app_results.py` decides whether the Mac job's tests passed (see "The verdict of the Mac job" below). The check loads that script and gives it made-up results: some it must refuse (a test that failed on both attempts, a second attempt that never ran the failed test, a bundle that cannot be read, no screenshot, a test name that is not a plain identifier) and some it must accept (a run that passed at once, a marked pass on the second attempt). A case that goes the wrong way fails the run, and so does a script that is missing or cannot be loaded (`FAIL (self-test): tools/app_results.py: could not be loaded …`). When you change what the script accepts, add the case that proves it.
4. **`swift test --package-path Core`**, when `swift` is on PATH. Exit 0 with no countable passed test is a failure.

The last line says what happened:

| Last line | Meaning |
|---|---|
| `check.py: PASS: 28 repo rules passed, 329 mutants caught, 35 allowed variants passed, 27 app-result cases refused and 7 accepted, 144 Swift tests passed` | a full run (the counts grow with the rules and the tests) |
| `check.py: PARTIAL: … Swift tests NOT run` (after `NOT a full run: Swift tests skipped`) | no `swift` here (the owner's PC); rules only, exit 0 |
| `check.py: FAILED: …` | exit 1; the `FAIL:` lines above say why |

`CHECK_REQUIRE_SWIFT=1` turns the skipped Swift tests into a failure. Both workflows set it.

### What the rules check

| Rule | It fails on |
|---|---|
| both workflows exist | `pr-check.yml` or `ios.yml` missing |
| actions pinned | a `uses:` that is not `owner/repo@<40-hex SHA> # vX.Y.Z`, or is written in another shape (flow mapping, quoted key) |
| top-level permissions | anything but `permissions:` / `contents: read` at the top of a workflow |
| no `${{ }}` inside `run:` | an expression in a script; outside scripts, an expression anywhere but an `if:` or a key directly under `env:`, `outputs:` or `concurrency:`; an expression anywhere inside a block scalar that is not a `run:` script, whatever its line looks like. Every line is read, a line that starts with `#` too |
| timeouts | a job without `timeout-minutes: <number>` |
| secrets | the word `secrets` on any line outside `ios.yml`, a line that starts with `#` too; in `ios.yml`, a secret that is not a signing secret, or is anywhere but the `env:` of a single `run:` step (not a job's `env:`, not a step that `uses:` an action, not a comment); `pull_request_target` anywhere |
| triggers | `pr-check.yml` not on exactly `pull_request` + `push`; `ios.yml` not on exactly `workflow_dispatch`; a `write` permission outside `ios.yml` |
| concurrency | `ios.yml` not in group `ios-mac` with `cancel-in-progress: false`; another workflow naming `ios-mac`; `pr-check.yml` without a group |
| Xcode pin | `XCODE` / `XCODE_BUILD` missing, or different between the two workflows; no `xcode-select` of the pin |
| the judge | `continue-on-error` or `defaults:` on any line of any workflow; a top-level key other than `name`, `on`, `permissions`, `concurrency`, `jobs`; in `pr-check.yml`, an `on:` block that is not exactly `pull_request` and `push`, each with `branches: [main]` (no path filter); a `check` job without the check step (`run: python3 tools/check.py`, `env:` with only `CHECK_REQUIRE_SWIFT: "1"`, no key but `name:` beside them), with any key but `runs-on`, `timeout-minutes`, `steps`, or with a step that is not the check step, the checkout (`with:` only `persist-credentials: false`) or the version prints; in `ios.yml`, a job with a key other than `runs-on`, `timeout-minutes`, `env`, `steps` or an `env:` variable other than `XCODE`, `XCODE_BUILD`, or whose first four steps are not: the main-only guard (character for character), the checkout, the Xcode selection (its script matches `IOS_SELECT_XCODE_SHA256`) and the check step |
| app results counted | `tools/app_results.py` missing; the `app` job of `pr-check.yml` without exactly one step that counts the results, written as `run: python3 tools/app_results.py count "$OUT"` and nothing else: a pipe, `\|\| true`, `\|\| :`, `; true`, a `set +e` line, an `exit 0` after it, an `if:`, `env:` or `shell:` on the step, a second counting step, the step in another job, another script |
| Core imports | a `Core/Sources` file importing anything but Foundation; a Core test importing more than Foundation, Testing, XCTest, WorkoutCore |
| App imports | an `App/` Swift file importing a module that is not in `APP_IMPORTS` |
| no networking API | `URLSession`, `URLRequest`, `NWConnection`, `WKWebView`, `AsyncImage`, `CFSocket…`, `CFStream…` and the like in `App/` or `Core/`, and any web address (`https://`, `http://`, `ws://`) outside a `//` comment, since `Data(contentsOf:)` fetches whatever URL it is given |
| Swift only | a `.m`, `.mm`, `.c`, `.h` or similar file under `App/` or `Core/` (the Swift rules could not read it) |
| readable | a file the rules read that is not UTF-8 text (a binary property list, for one) |
| no remote package | a remote package in the Xcode project, a `.package(` in a `Package.swift`, a tracked `Package.resolved`, Podfile or Cartfile |
| privacy manifest | `App/Roundsmith/PrivacyInfo.xcprivacy` missing or unreadable, tracking on, a tracking domain, a collected data type; `NSPrivacyAccessedAPITypes` other than exactly one entry, `NSPrivacyAccessedAPICategoryUserDefaults` with the one reason `CA92.1` (a second category or reason, another reason, the entry or the key missing, the entry twice) |
| project identity | a device family other than iPhone, no target with bundle ID `com.roundsmith.app`, an iOS minimum other than 18.0, a Swift version other than 6.0 |
| background modes | anything but exactly `audio`, declared once: a `UIBackgroundModes` array in `App/Roundsmith-Info.plist`, which both configurations of the app target name as `INFOPLIST_FILE`. It fails on: no declaration (cues would stop when the screen locks); any other mode; the mode as an `INFOPLIST_KEY_UIBackgroundModes` build setting; the key in any other `.plist` under `App/`; the key written anywhere the rule does not read (an `.xcconfig`, an `xcodebuild` command line in a workflow, nested in a property list); an `INFOPLIST_FILE` that is another file, or that is set in an `.xcconfig` or a workflow. For the build that is uploaded (see "The Release Info.plist" below) it also fails on: app configurations other than exactly `Debug` and `Release`; one of them without an unconditional `INFOPLIST_FILE` or without `GENERATE_INFOPLIST_FILE = YES`; a `PBXShellScriptBuildPhase` or `PBXBuildRule` in the project; `INFOPLIST_PREPROCESS…`, `INFOPLIST_PREFIX_HEADER` or `INFOPLIST_OTHER_PREPROCESSOR_FLAGS` anywhere; a missing shared scheme, or one whose archive action is not `Release` or whose test action is not `Debug`; an `xcodebuild archive` line in `ios.yml` without `-configuration Release` on it |
| audio in one place | `AVAudioSession`, `AVAudioEngine`, `AVSpeech…` (the synthesizer, voices, utterances), `AVAudioPlayer…`, `AVPlayer`, `AudioServices…` in app or Core code outside `App/Roundsmith/Audio/` (test targets may name them); a `setCategory` line anywhere without `.mixWithOthers` on the same line, so write each call on one line; `requestPersonalVoiceAuthorization` or `personalVoiceAuthorizationStatus` anywhere; `speak(` anywhere but `Audio/VoicePreview.swift` (the sample in Settings); in that file, a count of `AVSpeechSynthesizer(` that differs from the count of `.usesApplicationAudioSession = false`, the property written any other way, or `.init()`; `usesApplicationAudioSession` in any other file |
| no other keep-alive | `BGTask…`, `beginBackgroundTask`, `performExpiringActivity`, `CLLocationManager`, `.playAndRecord`, `.interruptSpokenAudioAndMixWithOthers` in `App/` or `Core/` |
| no entitlements | a `.entitlements` file anywhere, or `CODE_SIGN_ENTITLEMENTS` in the project, an `.xcconfig` or a workflow |
| SwiftData local | outside `App/Roundsmith/Storage/StoreFactory.swift` (test targets too): the word `ModelConfiguration`, `ModelContainer(`, `.modelContainer(`, `.init(for:`, and `ModelContainer` as anything but a type annotation (`: ModelContainer`, `-> ModelContainer`). In that file: a `ModelConfiguration` not followed by `(`, or on a line without `cloudKitDatabase: .none` once per configuration (so write each on one line); a `ModelContainer(` line without `migrationPlan:` and `configurations:`, or with `[]`; any `.init(`. Anywhere in `App/` or `Core/`: `DataStoreConfiguration`, `NSPersistent…`, `NSManagedObject…`, `CKContainer` and the like, `NSUbiquitous…`, a ubiquity container |
| no store wipe | `deleteAllData`, `.erase` (called or passed as a method, with or without backticks), `destroyPersistentStore` or `delete(model:` in `App/` or `Core/`; and in the app's own code (`App/Roundsmith/`) `removeItem`, `moveItem`, `replaceItem…`, `trashItem`, `copyItem`, `createFile`, `write(to:` and `write(toFile:`, `FileHandle(forWritingTo:` / `forUpdating:` (also as `.init(forWritingTo:` from the type alone), `OutputStream`, and the C calls `unlink(`, `remove(`, `rename(`, `open(`, `fopen(`, `truncate` and `ftruncate` and the write flags `O_WRONLY`, `O_RDWR`, `O_CREAT`, `O_TRUNC`, `O_APPEND` (bare or behind a module name; `list.remove(at:)` is fine, and the app's own `open` functions are called through their type, `Self.open(` or `StoreFactory.open(`, never bare), since the app writes no file of its own. Each file is matched as one text, twice: once without `//` comments, once also without block comments and string contents, and a match in either reading fails. So a label on the next line counts, and so does one behind a `/* */`. The test targets may use the file calls on temporary folders |
| schema V1 frozen | `App/Roundsmith/Storage/SchemaV1.swift` missing, or its text not matching `SCHEMA_V1_SHA256` |
| required-reason API: UserDefaults in one file | `UserDefaults` anywhere but `App/Roundsmith/Settings/SettingsStore.swift` and its test `App/RoundsmithTests/SettingsStoreTests.swift`; `suiteName` or `removePersistentDomain` anywhere but that test (which makes a throwaway domain and removes it); in the store file, `register(`, `dictionaryRepresentation`, `persistentDomain`, `setPersistentDomain`, `volatileDomain`, `setVolatileDomain`, or a `let`/`var` line naming `UserDefaults` that is not `private`. Everywhere, both permitted files included: `NSUserDefaults`, `AppStorage` (and so `@AppStorage`), `CFPreferences…`, `systemUptime`, `mach_absolute_time`, file creation and modification dates (`creationDate`, `modificationDate`, `creationDateKey`, `contentModificationDateKey`), `fstat`, `getattrlist`, `statfs`, `statvfs`, `systemFreeSize`, `systemSize`, volume capacity keys, `activeInputModes` in `App/` or `Core/` |
| private files | anything under `store/` tracked or about to be, `store/` not in `.gitignore`, a key or profile file |

`tools/app_results.py` is read like `tools/check.py`: a change to it is a sensitive diff. The count step is pinned to one exact line because anything around the command can throw its exit code away; that is also why the script writes the step summary itself instead of being piped into `tee`.

A new framework in the app means adding it to `APP_IMPORTS`. That edit is to `tools/check.py`, so it is a sensitive diff and the reviewer reads it. Networking, analytics and third-party modules never go on the list.

The app has no entitlements, and the rule refuses any. An entitlement can switch on what no import shows: SwiftData starts syncing to iCloud as soon as the app has an iCloud container. Lifting the rule (for iCloud, HealthKit, or any capability) is the owner's decision before any code, like every change to the privacy rules.

The SwiftData rule is the second lock, not the first. What rules iCloud out is that the app has no entitlements: without an iCloud container nothing can sync, whatever a configuration says. The rule makes sure that every store is made in one file with `cloudKitDatabase: .none` (the default is `.automatic`), so the store would stay local even if an entitlement were added one day. In the factory file the words are counted in code only: a `cloudKitDatabase: .none` in a `//` or `/* */` comment or inside a string literal does not count (`swift_bare` in `tools/check.py`). `swift_bare` does not understand raw strings or regex literals, so a raw string (`#"`) anywhere in the factory file fails the rule, and so does any `/` in its code outside comments and plain strings (a regex literal such as `/"""/`, or a division, which the file does not need): either could otherwise hide the rest of the file from it. Outside the factory `.init(` followed by `for:` is refused on one line and across lines. It compares text and knows the spellings above; it narrows, it does not prove.

The schema pin is load-bearing. Phones hold stores in the shape of `SchemaV1.swift`. A store is a set of SQLite files and none can be committed as a fixture, so the test that a later build still opens a version 1 store writes one from the types in that file and reopens it through the migration plan. If the file were edited in place, that test would build the edited shape and pass while real stores failed to open. `SCHEMA_V1_SHA256` is the SHA-256 of the file's text as UTF-8 with LF newlines, not of its bytes on disk: a Windows checkout with `core.autocrlf=true` has CRLF on disk and the same hash. The failure message prints the hash of the text it found. Changing what is stored means a new schema file and a migration stage; the pin changes only in a PR whose reviewer agrees the file may change (before the first upload of a build that contains it, or never).

**The Release Info.plist.** Only `ios.yml` builds the Release configuration; `pr-check` builds and tests Debug, and `AppSetupTests` reads the background modes of that built Debug app. What `tools/check.py` adds for Release is everything that can be read from tracked text: both configurations name the same partial plist without a condition and keep the generated keys, nothing in the project can rewrite the plist during a build (no preprocessing, no script phase, no build rule), the scheme archives `Release`, and the archive command in `ios.yml` says `-configuration Release` (the command line overrides the scheme; the rule reads that line, it does not edit the workflow). It does not prove what is inside the app that is uploaded. That takes a step in `ios.yml` that reads `UIBackgroundModes` from the archived app, which is a workflow change with its own design read and is not there yet.

The required-reason rule is a tripwire. The privacy manifest's `NSPrivacyAccessedAPITypes` holds one entry, UserDefaults for reason CA92.1 (information only the app itself can read), for the four settings `SettingsStore` keeps. That is true only while the app's own code names no other API on Apple's list and reaches UserDefaults only through that one file, in the app's own domain (`.standard`, no shared container). The manifest rule pins the entry and the required-reason rule pins the code; a change to either is a privacy manifest change, a sensitive diff the reviewer reads first. The rule knows the common spellings; it narrows, it does not prove.

The judge rule narrows how a workflow edit can switch the check off; it does not make the check tamper-proof. It compares text, so a harmless rewording of the check step, the guard or the `Select Xcode` script of `ios.yml` goes red too: change the constant in `tools/check.py` in the same PR (for the script, the new SHA-256 is that of its non-blank lines, each stripped, joined by newlines; `script_hash` computes it). An edit to `tools/check.py` itself can still remove a rule or a mutant, and nothing sets a floor under the counts in the last line. Both stay visible in two places: the diff, which is sensitive and read by the reviewer, and the last line, whose counts only go down when something was removed.

The workflow rules read YAML line by line. Write workflows in plain block style: one key per line, no flow mappings (`{a: b}`), no quoted keys. A comment goes on its own line; the one trailing comment is the required `# vX.Y.Z` after a pinned `uses:`. A comment cannot contain `${{`, the word `secrets`, `continue-on-error` or `UIBackgroundModes`: a line that starts with `#` is content when it sits inside a block scalar, so the rules read those lines like any other.

## `pr-check.yml`: every PR and every push to main

No secrets, read-only token, plain `pull_request`.

| Job | Runner | Does |
|---|---|---|
| `check` | `ubuntu-24.04` | `python3 tools/check.py` with `CHECK_REQUIRE_SWIFT=1`. The image ships a Swift 6 toolchain with Swift Testing, so nothing is installed. |
| `changes` | `ubuntu-24.04` | Lists the changed files. Output `app` is true when one is under `App/`, `Core/` or `.github/workflows/`, and also when the range cannot be read. |
| `app` | `xcode-27` (Mac) | Only when `changes` says so. Selects the pinned Xcode, picks the newest plain iPhone simulator and starts it, `xcodebuild build-for-testing`, waits until the Simulator has booted, then `test-without-building` twice: the unit tests, then the UI tests (a failed run of either is repeated once, see below). Then it exports the screenshots and summaries and counts: at least one unit test and one UI test passed, none failed, at least one screenshot. Last, it uploads the artifact and prints the iPhone sizes the runtimes support. |

The `app` job shows as skipped on a PR that does not touch those paths; that is a pass.

Simulator builds need no certificate: no team is set and Xcode gives them a local ad-hoc signature.

Concurrency: one group per PR, and a new push cancels that PR's older run. Runs on main each have their own group and are never cancelled. The group is not `ios-mac`.

A `pull_request` run uses the workflow file of the PR merged into main, so a PR that edits `pr-check.yml` is tested by its own edit. "Re-run" of an old run uses the old file.

### The artifact `app-test-results`

Uploaded after a failed test run too. Get it with `gh run download <run id> -n app-test-results -D <a folder under store/>`.

| File | What it is |
|---|---|
| `summary.json` | the verdict, readable without a Mac: `result`, `passedTests`, `failedTests`, `skippedTests`, `screenshots`, `repeated` (what needed a second attempt), `problems` (why it is not a pass), `line` (the last line), and per bundle its result and failures. Written by the export step, so a red run has it too |
| `screenshots/` | the PNG files the UI tests attached, and `manifest.json` naming them. Each picture has `attempt: 1` or `2`; a test that ran twice has only its second attempt's pictures here |
| `unit.xcresult`, `ui.xcresult` | the result bundles of the first attempt of the unit tests and of the UI tests |
| `unit-summary.json`, `unit-tests.json`, `ui-summary.json`, `ui-tests.json` | what `xcresulttool get test-results summary` and `… tests` say about each bundle |
| `unit-repeat.xcresult`, `ui-repeat.xcresult` and their `-summary.json`, `-tests.json` | only after a repeat: the second attempt |
| `first-attempt-summary.json`, `first-attempt-screenshots/` | only after a repeat: the summary of each first attempt that was repeated (under `unit` and `ui`), and every picture of the first UI attempt |

A bundle that a stopped run left incomplete is in the artifact as it is; the export step says `incomplete result bundle` and reads nothing from it.

### The Simulator, and the one repeat

A cold Simulator has failed tests that were fine: on PR #2 it took 5.5 minutes to boot inside the test step, the UI test then failed with `Application 'com.roundsmith.app' does not have a process ID`, and the same commit passed on a re-run. Two things answer that:

- The Simulator is started before the build and the job waits for `xcrun simctl bootstatus` (10 minute limit) before any test runs.
- A failed test run is repeated once, after the Simulator is shut down and booted again.

The unit tests and the UI tests are two steps, because one attempt at everything takes 15 to 20 minutes and nearly all of it is UI tests. On PR #8 a unit test failed 72 seconds into a combined step; the step ran every UI test before it repeated anything, and the repeat ran into the step's limit.

- **Unit tests** (`-only-testing:RoundsmithTests`, a few seconds of tests): a failed run is repeated whole into `unit-repeat.xcresult`.
- **UI tests** (`-only-testing:RoundsmithUITests`): they run after failed unit tests too, so one Mac run shows every failure. A failed run is repeated into `ui-repeat.xcresult`:
  - on a pull request, the second attempt runs every UI test except those that passed by name on the first (one `-skip-testing:RoundsmithUITests/<Class>/<method>` each). A test that failed runs again, and so does one that never ran. A name that is not two plain identifiers is not skipped. With nothing to skip (no readable first bundle, or no test named as failed) it runs them all;
  - on a push to main, the second attempt runs every UI test. A test that fails only when it runs after another would pass alone every time; on main it gets no such chance.
- A UI test may take 8 minutes (`-default-test-execution-time-allowance 480`; the slowest takes about 4), so a test that hangs fails under its own name.

Limits: build 20 minutes, Simulator wait 10, unit tests 20, UI tests 60, export 10, the job 130 (their sum, up to 6 minutes for the iPhone size table, and a few for the steps without one). The UI limit holds a first attempt with one test hung to its 8 minutes (about 28), a slow restart (6) and a whole second attempt (20). The unit tests are Swift Testing tests, which the per-test allowance does not stop, so the step stops each unit attempt after 8 minutes itself (one takes about 5.5, nearly all of it xcodebuild and the app starting). When a first attempt stopped this way leaves no bundle, or one with no `Info.plist`, the count reads it as "did not run" or "could not be read" and the run stays red even if its repeat passes. That has not yet happened on a real runner; if xcodebuild does finish the bundle when stopped, the repeat decides as for any failure. Each `xcresulttool` call in the export step has 50 seconds. The `app` job of a run that passes takes about half an hour (29.5 minutes in run 50225629365); a run with one repeat of each kind took 44 (run 50208853558).

### The verdict of the Mac job

`tools/app_results.py` gives it, in two steps:

- **Export screenshots and summaries** (`export`, runs after failed tests too) reads every bundle with `xcresulttool`, exports the pictures and writes the JSON files above. It writes; it does not judge.
- **Count tests and screenshots** (`count`) reads those files and prints the last line. It passes only when: the unit tests and the UI tests each have a first bundle that can be read; each kind either passed at once or has a second bundle that passed; every test that failed first is listed **by name as passed** in the second bundle (so a second attempt that ran nothing, or something else, is not a pass); no test is left failed; at least one test of each kind passed; `screenshots/` has a picture.

Whether a repeat happened is read from the bundles (a `-repeat` bundle, or a first bundle that did not pass), not from a variable a step set.

| Last line | Meaning |
|---|---|
| `App tests PASS: 161 passed, 0 failed, 0 skipped, 50 screenshot(s)` | everything passed at once |
| `App tests PASS: … , on the second attempt: unit tests CueGraphTests/aPhrase…(); UI tests BuilderUITests/testX()` | a pass that needed a second attempt, with each test that failed first. The run also has a warning |
| `App tests FAILED: … : <why>` | not a pass; the step fails |

**Reading a pass on the second attempt.** It does not clear a PR by itself. It counts as green only when the review verdict names the test that failed first and the cause found in `first-attempt-summary.json` (and the first attempt's pictures for a UI test). The same test named on two runs is a bug card, not a pass. A test that fails on some runs and passes on others is a bug to find, not a flake to accept, unless the first attempt shows the Simulator never answered.

### The iPhone sizes on the image

The step `List the iPhone sizes the runtimes support` prints, for every iOS runtime on the runner, each iPhone type it can simulate with its screen size in points, smallest first, and whether a simulator of that type is already made. It is information for choosing a small phone to test on; no test runs on any of them, and the step cannot fail the job. It runs last, after failed tests too, because while the Simulator was booting `simctl list runtimes` took more than a minute; when the runtimes still cannot be listed it prints every iPhone type Xcode knows, without the runtime column. The size is read from the device type's bundle: any property list in it with a width and a height in one dictionary under a screen or display key, and the scale beside them; physical and cut-out measures (dpi, mm, corner, housing and the like) are not taken for a size. On Xcode 27.2 the sizes are in `capabilities.plist` (`profile.plist` has no screen keys). Pixels with no scale found are shown as pixels, and a device type that cannot be read gives one row that says so. When none is found, the step prints that bundle's property lists and files once, below the tables.

What it showed on image `xcode-27` with the iOS 27.2 runtime (run 50225629365): the runtime supports 33 iPhone types, from the iPhone SE (2nd and 3rd generation, 375 x 667 pt) and the 12 and 13 mini (375 x 812 pt) up to the 18 Pro Max (440 x 956 pt). Simulators already made on the image: iPhone 17e (390 x 844), 17 and 18 Pro (402 x 874), Air (420 x 912), 18 Pro Max (440 x 956), and the Duo on its own runtime. A 375-pt phone can be made with `xcrun simctl create` from its device type; whether to test on one, and how often, is the owner's decision (it costs Mac minutes).

### When the Mac job never starts

The `app` job has twice ended as `cancelled` after about 15 minutes with no step run: no Mac runner picked it up. Nothing in the repo causes or fixes that. `gh run view <run id>` shows the job cancelled with no steps. Start it again with `gh run rerun <run id> --failed`, which re-runs the cancelled job and keeps the green ones; the head sha stays the same, so a review verdict still holds.

### Reading a failed Mac run

1. `gh pr checks <n>` gives the run; `gh run view <run id> --log-failed` prints the failed step only.
2. The step name says what kind of failure it is:
   - **Select Xcode**: the image no longer has the pinned Xcode (see the pin below).
   - **Start the simulator** / **Wait for the simulator**: the Simulator did not boot. Re-run the job.
   - **Build for testing**: a compile or project error. Search the log for `error:`; the end of the log lists `The following build commands failed`. Fix every error in one push.
   - **Unit tests** / **UI tests**: a test failed on both attempts, or the step ran into its limit. The log names the test (`✘ Test …` for Swift Testing, `Test Case … failed` for a UI test). Download the artifact: `summary.json` has the failures, and a UI failure has a screenshot.
   - **Export screenshots and summaries**: `xcresulttool` or the script itself broke; the bundles are still uploaded.
   - **Count tests and screenshots**: the test steps were green but the count is not; the `App tests FAILED:` line says why (no screenshot, a bundle that cannot be read, a test that failed first and is not named as passed on the second attempt).

## `ios.yml`: sign and upload to TestFlight

Manual only: `gh workflow run ios.yml -f version=1.0.0`. The `ios-release` skill has the full procedure. Steps:

1. Refuse any ref but `main`.
2. Select the pinned Xcode; fail if the iOS SDK is below 27.
3. `python3 tools/check.py` on the commit being released.
4. Archive unsigned (`CODE_SIGNING_ALLOWED=NO`) with the version and build number set on the command line.
5. Export: Xcode signs with automatic signing and the App Store Connect API key (`-allowProvisioningUpdates`), creating the distribution certificate and profile itself, and uploads. This step has a 15 minute timeout, so a hung upload fails and can be re-run.

It is the only workflow that reads secrets: `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY`. Each reaches a script only through that step's `env:`. The version input is checked against `^[0-9]+(\.[0-9]+){1,2}$` before use.

The first step refuses any ref but `main`, so a release is built from reviewed code as long as the workflow file itself is main's. It sits in the file itself, so it does not hold against a branch that edits the file. A GitHub environment `release`, deployable from `main` only, exists, but `ios.yml` does not use it yet and the four values are still repository secrets. Until `ios.yml` names the environment and the four values move into it (a later change to `ios.yml` and to `tools/check.py`, whose rule refuses an `environment:` key today), the guard step in the file is the only guard.

It runs in the concurrency group `ios-mac` with `cancel-in-progress: false`. GitHub keeps one pending run per group, so start release builds one at a time: a third run started while one is building and one is waiting cancels the waiting one.

The four secrets and the app record for `com.roundsmith.app` in App Store Connect exist, and the workflow has uploaded its first build: run 49885521341, version 0.1.0, build 11.

### Build numbers

Build number = `GITHUB_RUN_NUMBER × 10 + GITHUB_RUN_ATTEMPT`: run 7, first attempt, is build 71; "Re-run" of the same run is 72. App Store Connect rejects a repeated build number. This repeats none as long as the workflow file keeps its name (GitHub restarts run numbers for a renamed or re-created workflow file; after that, raise the multiplier or add an offset so numbers stay above the last upload). A tenth attempt is refused, because it would take the next run's first number: start a new run instead. The number and version are printed in the run summary. The `1` and `1.0` in the Xcode project are placeholders the workflow overrides.

## The Xcode pin

Both Mac jobs run on the `xcode-27` runner image and select exactly one Xcode, so a PR compiles with what a release compiles with:

```yaml
env:
  XCODE: "27.2"
  XCODE_BUILD: "27B52"
```

The step fails, with no fallback, when `/Applications/Xcode_<XCODE>.app` is missing or `xcodebuild -version` reports another version or build id (a beta or RC has another id).

To bump it: look up the versions on the image (`images/macos/xcode-27-arm64-Readme.md` in `actions/runner-images` lists each Xcode with its build id), change `XCODE` and `XCODE_BUILD` in **both** workflows in one PR (`tools/check.py` fails when they differ), and let the PR's `app` job prove it. When GitHub drops the pinned Xcode from the image, the `Select Xcode` step fails and lists what is installed.

## The Xcode project (`App/Roundsmith.xcodeproj`)

Hand-written and committed; no generator. Three targets: `Roundsmith` (the app), `RoundsmithTests` (unit tests, Swift Testing, hosted in the app), `RoundsmithUITests` (XCTest UI tests). One shared scheme, `Roundsmith`, builds the app and runs both test targets.

- **Adding a file needs no project edit.** The three folders `App/Roundsmith/`, `App/RoundsmithTests/` and `App/RoundsmithUITests/` are file-system synchronized groups: every file in a folder belongs to that folder's target. Put a Swift file, an asset or a resource in the folder and it is built.
- `Core/` is a local package reference (`../Core`), product `WorkoutCore`, linked into the app only. Unit tests reach app code with `@testable import Roundsmith`.
- The Info.plist is generated from `INFOPLIST_KEY_…` build settings in the project (display name, launch screen, orientations, `ITSAppUsesNonExemptEncryption = NO`) and merged with one partial file, `App/Roundsmith-Info.plist`, which holds only `UIBackgroundModes = [audio]`. Both configurations of the app target name it as `INFOPLIST_FILE` and keep `GENERATE_INFOPLIST_FILE` on. It sits beside the synchronized folder, not in it, so it is not also copied into the app as a resource. The unit test `AppSetupTests` runs inside the built app and fails unless its background modes are exactly `audio` and the generated keys are still there. The three Swift rules read code with `//` comments left out.
- Swift 6 language mode everywhere. The app target also sets `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES` (what Xcode sets for a new app): app code is main-actor isolated unless it says otherwise. The test targets do not set them, so a unit test of app code is marked `@MainActor`.
- UI tests are XCTest classes with `@MainActor` test methods; Swift Testing cannot drive UI tests on the pinned Xcode. A UI test takes every screenshot with the one `shoot` helper in `UITestSupport.swift` (attached with `lifetime = .keepAlways`); those are what the artifact carries. The helper pictures the whole screen and, with the app in landscape, turns the picture upright: a screenshot of the app taken in landscape comes out as the unturned portrait picture in the left part of a landscape canvas with the rest black. The helper fails the test when a picture's shape does not match how the app is turned or its far edge is a black band.
- The app icon (`Assets.xcassets/AppIcon.appiconset/`) is the owner-approved "Rounds ring": a hammer inside a timer ring cut into five steps, one colour per kind, on near-black. It has three pictures, listed in `Contents.json`: the usual one, one for the dark Home Screen, and one in greys for the tinted one. `python tools/make_icon.py App/Roundsmith/Assets.xcassets/AppIcon.appiconset` redraws all three (needs Pillow; run by hand, not in CI). A change to it is the owner's brand decision.
- Object ids in `project.pbxproj` are 24 hex characters and only need to be unique in the file.

## Pinned actions

| Action | Version | Commit |
|---|---|---|
| `actions/checkout` | v5.1.0 | `fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09` |
| `actions/upload-artifact` | v7.0.2 | `cf430e030ddbb5b0abf93d22962f4752f3646cd9` |

To bump one, resolve the tag yourself and follow an annotated tag to its commit: `gh api repos/actions/checkout/git/ref/tags/<tag>` (when `object.type` is `tag`, `gh api repos/actions/checkout/git/tags/<object.sha>` gives the commit). Never copy a SHA from another file or a web page unverified.
