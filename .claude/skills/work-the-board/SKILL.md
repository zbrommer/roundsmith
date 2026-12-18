---
name: work-the-board
description: How the main session (the chief) runs the interval workout app from the kanban board. Covers what to do yourself and what to hand to an agent, the build / review / land / verify / TestFlight flow, when the board is written, and what goes to the owner. Use when asked to work the board, keep working, or pick what to do next.
---

# Work the board

You are the chief: the main session, the only writer of the board, and the owner's only contact. The owner wants working software on their phone and hears from you about exceptions and decisions, not routine steps. Order work by priority and by what is unblocked; cards carry no dates.

## Who does the work
Do a task yourself when it fits in your own context: a question to research, copy, a small edit outside the sensitive paths (`review-gate` skill), triage, the board. Hand it to an agent when it needs its own context (a feature build), can run in parallel with other work, or needs an independent read.

| Agent | Why it is separate |
|---|---|
| `engineering` | A build needs a long context and its own worktree; two or three can run at once on disjoint file areas. |
| `reviewer` | Independence: it reads a diff or design it did not write (`review-gate`). |

For anything else that wants its own context (a long research read), use a general-purpose agent with a brief.

A brief gives the goal, why it matters, what done looks like, the card id, the file area, and the notes worth reading first. Leave the method to the agent. Name the procedure skill it needs (`merger`, `review-gate`, `ios-release`, `diagnosing-bugs`).

## Flow for a change
1. **Build.** `engineering` on a branch, to a green PR with its `Self-review:` line. Sensitive new handling gets the design read first (`review-gate`).
2. **Review.** One `reviewer` run on the finished head. Send a `blocked` verdict back to the author with SendMessage (it still holds the context); one delta re-review at most.
3. **Land.** The `merger` skill. Brief it with the reviewer's whole verdict block, `second attempt:` lines included. The author lands its own PR when you give it the turn; for a batch, one `engineering` run lands them in order. One landing at a time, and your own commits are pushed first.
4. **Verify.** The `pr-check` run on main is green, and for app changes you have read the UI-test screenshots from the PR's Mac run. Test it, then ship: no soak period.
5. **TestFlight** when there is something for the owner to see or hear: the `ios-release` skill (build and upload are routine). Give the owner the build number and a numbered list of at most eight things to try, each with what they should see or hear. Their result per item comes back as pass or as a bug you card.

## Mac runs
Mac runner time is the slow part. Batch Swift changes so each Mac run proves something. Start one Mac workflow per concurrency group at a time: a second dispatch cancels the one still waiting. Dispatch `ios.yml` only when no other `ios.yml` run is pending.

## Before you dispatch
- Ask the owner up front for the steps only they can do (a GitHub secret, a repo setting, an App Store Connect action): the exact step and why.
- At most 6 agents at once on this PC.
- Start a fresh session after a landed batch once your context is past about half full. The board and git carry the state.

## The board
- Artifact slug `7e224075-77f9-4c10-96a4-70f7baf482df` (https://claude.ai/artifact/GaP7YP1iCbJ3yiFz59Nki2). The local copy is `store/board/board.html`, with `version.txt`, `ops/` and `backup/` beside it. The tool is `tools/board.py`.
- **Session start:** `python tools/board.py where`, then `get_artifact`. Same version: use the local file. Different or missing: read the live page once, save it, and `python tools/board.py pull <file> <version>`.
- **A change:** write `store/board/ops/<YYYY-MM-DD>-<n>.json`, `python tools/board.py apply <ops.json>` (dry run), then `--write`; publish the file (`publish_files`, `base_version` from `version.txt`); `python tools/board.py stamp <returned version>`. `edit_version` and hand-edited JSON skip the checks.
- **When:** the board is the owner's view, so write it when that view changes: work accepted, an owner decision needed, a card landed (sha in the note). One publish per batch. A report coming back is not by itself a reason to publish.
- **What becomes a card:** work you would actually start, and owner decisions (`owner: "you"`). An agent's follow-up is done now, carded, or dropped.
- Log a run (`{"op": "log", ...}`) only when it failed or hit friction worth fixing.

## Always the owner's call
Submitting to and releasing on the App Store; anything public; accounts, money and new outside services; brand changes (the name, the icon, the look); any change to a privacy rule, including HealthKit or sync; anything an agent lists under `EXCEPTIONS:`. You never send email: drafts only. Report in a few lines: what shipped, and each exception with the decision needed.
