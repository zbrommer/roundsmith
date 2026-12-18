---
name: review-gate
description: The one review every change to the interval workout app passes before it lands, and the design read that sensitive work gets before code. Says which diffs are sensitive (workflows and signing, audio background mode, privacy, saved-workout schema), what the reviewer checks, what blocks a merge, and the verdict line the merger needs. Use when reviewing a PR or design, when self-reviewing before a push, and when deciding whether a PR may land.
---

# Review gate

Every PR gets one independent review of its finished head, by the `reviewer` agent, before the `merger` skill lands it. The author's self-review comes first and does not replace it. One reviewer reads the whole diff, once.

## Sensitive diffs
A diff is **sensitive** when it touches any of:
- `.github/workflows/`, signing or export settings, `tools/check.py` (the judge of every PR) or `tools/app_results.py` (which decides whether the app tests passed);
- the app's `Info.plist` background modes, entitlements or capabilities;
- the audio session: its category, options, activation, and how cues are scheduled in the background;
- the privacy manifest (`PrivacyInfo.xcprivacy`), or any new framework, API or package that reads or sends user data;
- the SwiftData schema of saved workouts, or anything that migrates or deletes them;
- App Store text that makes a claim about privacy or background audio.

Sensitive work has two extra rules:
1. **The author never clears its own sensitive diff.** The `reviewer` verdict is required whoever wrote it, the chief included.
2. **New handling gets a design read before code.** The author writes a short design note (what changes, what could fail or leak, how to undo it) and the reviewer reads it once: `build`, `build with these changes`, or `don't`. A point still in dispute after that one read goes to the chief, who decides or raises it to the owner.

## What the reviewer checks
1. **Does it do the card's job?** Bugs you are at least 80% sure of, with the input that triggers each.
2. **Timer truth.** Time left comes from a stored end date and the injected clock, never from counted ticks or `Date()` read inside the engine. Walk these through the changed code: pause then resume; skip and back at the first and last step and inside a repeat block; the clock jumping far past several steps at once (the app was suspended); a zero-length or single-step workout; the last round having no rest after it.
3. **Silent failures**, over every new `catch`, `try?`, default value, fallback, test and log line:
   - Hidden failure: can it hide a real failure while the run stays green? A skipped or failed outcome logs its own line and counts nothing as done.
   - Right reason: each new test has a mutant that turns it red through its assertion, not through a crash or timeout. A pass reads from a positive final line with a count.
   - Measured: does a test measure the result, or re-derive it from the same inputs?
   - Own guards: for each flag, counter or saved value the diff adds, what sets it, what clears it and what trips it falsely (backgrounding, an audio interruption, a second start, relaunch mid-workout).
   - Concurrency: state shared between the timer, audio callbacks and the UI is isolated to one actor; no `@unchecked Sendable` or `nonisolated(unsafe)` without a stated reason.
4. **Words are true.** Every changed sentence in `CLAUDE.md`, `docs/`, the store text and the app's own copy matches what the code does.
5. **Nothing removed to hide a bug.** A display fix makes the thing display correctly; a diff that deletes a visible element needs the card to ask for that.
6. **Sensitive diffs only: the protections.** Go through "Rules every change keeps" in `CLAUDE.md` and, for each rule the diff could touch, name the rule and the line that keeps or breaks it. Then:
   - Privacy: no networking API, analytics or third-party package; the privacy manifest and the "Data Not Collected" label are still true.
   - Background audio: the `audio` mode is used only to play spoken cues and beeps during a running workout; nothing keeps the app alive when no workout is running; other audio is ducked, never stopped, and is un-ducked when a cue ends and when the workout ends.
   - Saved workouts: a schema change has a migration, and a test that opens a store written by the old schema.
   - Workflows: a pinned action SHA, the narrowest `permissions:`, no `${{ }}` inside `run:`, no secret reachable from a `pull_request` run, `timeout-minutes` on every job.

A check is done when every item above that the diff can reach has a pass or a finding against it.

## What blocks
- Round 1: any bug at 80% or more; any HIGH or CRITICAL silent failure; any broken protection at any level; a test gap on timer math or saved workouts that would let a real break pass.
- Everything else is a follow-up: list it, and the PR lands.
- **One re-review at most**, on the delta only: `git diff <reviewed sha>..<new head>` and the code those lines call. It blocks only on HIGH or CRITICAL in the delta or on a protection. After it, remaining findings are follow-ups and the fix goes forward on main.

## Verdict
One line per PR, naming the head reviewed. The merger lands only a head that still matches it:

`#<n> <head sha7> review: clear` or `#<n> <head sha7> review: blocked (<file:line>, <one line>)`

Add `sensitive: yes|no`. A PR without the author's `Self-review:` line goes back for it first.

When the PR's `App tests PASS:` line says `on the second attempt`, add one line per test it names: `second attempt: <test>: <cause from first-attempt-summary.json>`. A cause you cannot find, or the same test named on an earlier PR's run, makes the verdict `blocked` (that test is a bug to fix first, not a flake). The merger refuses a second-attempt pass without these lines.

## Self-review (authors, before the push)
Run the `code-review` skill at `medium` on your worktree, wait for its findings, and go through items 2 and 3 yourself. Put `Self-review: code-review medium on <sha7>: <n> findings, <fixed / left: why>` in the PR body.
