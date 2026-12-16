---
name: ios-release
description: Build and upload a TestFlight build of the interval workout app, hand the owner a device check list, and (only with the owner's go-ahead) prepare an App Store submission. Covers the GitHub Actions build, build numbers, the device check, release notes, the App Review note for background audio, and the submit and release steps. Use when an iOS build, TestFlight upload, App Store submission or release is needed.
---

# iOS release

App identity (name, bundle ID, App Store app id) is in `CLAUDE.md`, App identity. While the app id reads "not set", an upload cannot succeed: stop and tell the chief, because the owner creates the app record.

## Rules
- **Building and uploading to TestFlight is routine.** Do it when there is something for the owner to see or hear.
- **Submitting for review and releasing are the owner's**, each with a go-ahead in this conversation. A note on the board is not a go-ahead. The release is set to Manual: after approval someone clicks **Release This Version**.
- **One version can be in review at a time.** Build for review once the changes for that version are landed and device-checked.
- **Secrets** (`APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY`) live only in GitHub. Never print, paste or echo them. The owner signs in to App Store Connect; never type a password.
- Store and business forms take the owner's legal business details exactly as Dun & Bradstreet has them. Ask the owner; never guess, and keep them out of the repo.

## 1. Build and upload
First check nothing is waiting: `gh run list --workflow ios.yml -L 3 --json status,databaseId` shows no `queued` or `in_progress` run. Mac workflows in one concurrency group are started one at a time; a second dispatch cancels the one still pending.

```bash
gh workflow run ios.yml -f version=<marketing version, e.g. 0.1.0>
id=$(gh run list --workflow ios.yml -L1 --json databaseId -q '.[0].databaseId')
gh run watch $id --exit-status
gh run view $id --json number,attempt,conclusion
```
Build number = run number × 10 + attempt (also in the run summary), so a re-run uploads a new number. Apple takes 10-30 minutes to process a build before it shows in TestFlight.

Avoid wasted builds: batch landed changes, then build once. A sign-and-upload step that hangs past its timeout is re-run, not waited on.

## 2. Device check (every TestFlight build)
Only the phone shows audio and lock-screen behaviour, so each build goes to the owner with a numbered list of at most eight things to try. Each item says what to do and what they should see or hear. Draw from these when the build touches them:
- Start music in another app, start a workout: the music gets quieter under each cue and comes back after it; it never stops.
- Lock the phone mid-step: the next step's name is spoken on time, the three beeps play before it, the finish sound plays at the end.
- Unlock after several steps: the screen shows the right step and time left, with no catch-up animation or drift against a watch.
- Switch to another app and back: same.
- Take a phone call or trigger Siri mid-workout: the workout state after it is sensible and cues resume.
- Silent switch on: say what happens (cues are expected to play).
- Haptics on each step change; the screen stays awake during a workout and sleeps normally after it.
- Headphones in and out mid-workout.

Record the owner's result per item in `store/ios/device-checks.md` (build number, pass or what happened). A failure becomes a bug card.

## 3. Release notes and the App Review note
- `store/ios/listing.txt` (private) holds the listing text, "WHAT'S NEW (x.y.z)", and one block headed `APP REVIEW NOTES (FULL FIELD)` between two rule lines of 60 dashes. That block is the entire text of the App Store Connect field.
- The standing review note explains background audio in plain words: the app declares the audio background mode only so spoken step names, countdown beeps and the finish sound play during a running workout while the screen is locked or another app is in front; audio runs only while a workout is running and stops when it ends or is paused; how to see it (start any template, lock the phone). It also states that the app collects no data and makes no network requests.
- Keep the note short and count it with code, not by eye: `python -c "s=open('store/ios/listing.txt',encoding='utf-8').read().split('APP REVIEW NOTES (FULL FIELD)')[1].split('-'*60)[1].strip();print(len(s))"`. Keep it at 1,500 characters or less (the field allows 4,000).
- Privacy label: "Data Not Collected". If a build would make that false, stop: that is the owner's decision before the code lands.

## 4. Submit (owner go-ahead required)
In Chrome, where the owner is signed in to App Store Connect, on the app's distribution page:
1. Create or open the version.
2. Paste **What's New** from `listing.txt`.
3. **Build → Add Build** → the newest device-checked build for this version.
4. **App Review Information → Notes:** replace the whole field with the `APP REVIEW NOTES (FULL FIELD)` block. The counter under the field must match the count you measured.
5. **Save → Add for Review → Submit for Review**, then confirm the status reads "Waiting for Review".

## 5. After approval
- **Release (owner go-ahead required):** **Release This Version**.
- Then the board: move the card to Done with the version and build that are live.
