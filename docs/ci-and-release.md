# CI and release

Read this when you touch `.github/workflows/`, `tools/check.py`, the Xcode project, signing, or build a TestFlight upload. Nothing here compiles on the owner's PC: GitHub Actions is the compiler, the test runner and the signer.

## The check: `python tools/check.py`

One command, Python standard library only. It runs three things in order; the Swift tests run only when the rules and their self-test pass:

1. **Repo rules** (`RULES` in the file). Each rule reads the repo and lists its failures with file and line.
2. **Self-test.** Every rule has mutants: the same files with one thing broken (a tag instead of a SHA, `import SwiftUI` in `Core/`, tracking switched on in the privacy manifest). A mutant its rule does not catch fails the run, and so does a mutant that can no longer be built. When you add a rule, add the mutants that prove it can fail. A rule can also have allowed variants (`ALLOWED`): repos it must still pass, such as the `audio` background mode in each of its two forms. A refused variant fails the run.
3. **`swift test --package-path Core`**, when `swift` is on PATH. Exit 0 with no countable passed test is a failure.

The last line says what happened:

| Last line | Meaning |
|---|---|
| `check.py: PASS: 27 repo rules passed, 314 mutants caught, 35 allowed variants passed, 144 Swift tests passed` | a full run (the counts grow with the rules and the tests) |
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
| `app` | `xcode-27` (Mac) | Only when `changes` says so. Selects the pinned Xcode, picks the newest plain iPhone simulator and starts it, `xcodebuild build-for-testing`, waits until the Simulator has booted, then `test-without-building` (unit tests and UI tests; a failed run is repeated once, see below). Then it counts: at least two tests passed, none failed, at least one screenshot exported. |

The `app` job shows as skipped on a PR that does not touch those paths; that is a pass.

Artifact `app-test-results`, uploaded after a failed test run too: `screenshots/` (PNG files the UI tests attached, with a `manifest.json` naming them), `Roundsmith.xcresult`, `summary.json` (counts and the failures, readable without a Mac). After a repeated test run it also holds `first-attempt.xcresult`, `first-attempt-summary.json` and `first-attempt-screenshots/`; everything else is from the second attempt. Get it with `gh run download <run id> -n app-test-results -D <a folder under store/>`.

Simulator builds need no certificate: no team is set and Xcode gives them a local ad-hoc signature.

Concurrency: one group per PR, and a new push cancels that PR's older run. Runs on main each have their own group and are never cancelled. The group is not `ios-mac`.

### The Simulator, and the one repeat

A cold Simulator has failed tests that were fine: on PR #2 it took 5.5 minutes to boot inside the test step, the UI test then failed with `Application 'com.roundsmith.app' does not have a process ID`, and the same commit passed on a re-run. Two things answer that:

- The Simulator is started before the build and the job waits for `xcrun simctl bootstatus` (10 minute limit) before any test runs.
- A failed test run is repeated once, after the Simulator is shut down and booted again. Both attempts run every test, so a broken test fails twice and the job fails. The test step has a 40 minute limit and the job 60.

A pass on the second attempt is marked: the run has two warnings, and the last line reads `App tests PASS: … on the second attempt`. Read `first-attempt-summary.json` then. A test that fails on some runs and passes on others is a bug to find, not a flake to accept, unless the first attempt shows the Simulator never answered.

### When the Mac job never starts

The `app` job has twice ended as `cancelled` after about 15 minutes with no step run: no Mac runner picked it up. Nothing in the repo causes or fixes that. `gh run view <run id>` shows the job cancelled with no steps. Start it again with `gh run rerun <run id> --failed`, which re-runs the cancelled job and keeps the green ones; the head sha stays the same, so a review verdict still holds.

### Reading a failed Mac run

1. `gh pr checks <n>` gives the run; `gh run view <run id> --log-failed` prints the failed step only.
2. The step name says what kind of failure it is:
   - **Select Xcode**: the image no longer has the pinned Xcode (see the pin below).
   - **Start the simulator** / **Wait for the simulator**: the Simulator did not boot. Re-run the job.
   - **Build for testing**: a compile or project error. Search the log for `error:`; the end of the log lists `The following build commands failed`. Fix every error in one push.
   - **Unit and UI tests**: a test failed on both attempts. The log names it (`Test case … failed`, or `✘ Test …` for Swift Testing). Download the artifact for the result bundle; a UI failure has a screenshot in it.
   - **Count tests and screenshots**: the tests passed but fewer than two ran, or the UI test attached no screenshot.

## `ios.yml`: sign and upload to TestFlight

Manual only: `gh workflow run ios.yml -f version=1.0.0`. The `ios-release` skill has the full procedure. Steps:

1. Refuse any ref but `main`.
2. Select the pinned Xcode; fail if the iOS SDK is below 27.
3. `python3 tools/check.py` on the commit being released.
4. Archive unsigned (`CODE_SIGNING_ALLOWED=NO`) with the version and build number set on the command line.
5. Export: Xcode signs with automatic signing and the App Store Connect API key (`-allowProvisioningUpdates`), creating the distribution certificate and profile itself, and uploads. This step has a 15 minute timeout, so a hung upload fails and can be re-run.

It is the only workflow that reads secrets: `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY`. Each reaches a script only through that step's `env:`. The version input is checked against `^[0-9]+(\.[0-9]+){1,2}$` before use.

The first step refuses any ref but `main`, so a release is always built from reviewed code. That guard is in the file a branch could edit; the lock that cannot be edited away is a GitHub environment limited to `main` that holds the four secrets, which is a repository setting only the owner changes.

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
- The app icon (`Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`) is the owner-approved "hammer hand": a blacksmith hammer as the hand of a timer ring, ember on cream. `python tools/make_icon.py <out.png>` redraws it (needs Pillow; run by hand, not in CI). A change to it is the owner's brand decision.
- Object ids in `project.pbxproj` are 24 hex characters and only need to be unique in the file.

## Pinned actions

| Action | Version | Commit |
|---|---|---|
| `actions/checkout` | v5.1.0 | `fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09` |
| `actions/upload-artifact` | v4.6.2 | `ea165f8d65b6e75b540449e92b4886f43607fa02` |

To bump one, resolve the tag yourself and follow an annotated tag to its commit: `gh api repos/actions/checkout/git/ref/tags/<tag>` (when `object.type` is `tag`, `gh api repos/actions/checkout/git/tags/<object.sha>` gives the commit). Never copy a SHA from another file or a web page unverified.
