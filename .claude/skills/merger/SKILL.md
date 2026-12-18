---
name: merger
description: Land green, reviewed Engineering PRs on main for the interval workout app (check the verdict, rebase-merge the reviewed head, or squash it when GitHub can't rebase, confirm the check on main, clean up the branch and worktree). Use when given the turn to land a PR, when asked to merge PRs, or after parallel Engineering branches go green.
---

# Merger

PRs land one at a time, by the Engineering agent the chief gave the turn to (a PR's author, or one agent for a batch). main has no built output to commit, so GitHub does the merge.

## Before you land
For each PR in your brief, in order:
- **Verdict.** Your brief carries the reviewer's verdict block per PR: the line `#<n> <head sha7> review: clear` and any `second attempt:` lines under it. `gh pr view <n> --json headRefOid,title,body,mergeable,statusCheckRollup` must show a head that starts with that sha, every check green, and `mergeable: MERGEABLE`. A newer head needs a fresh verdict; no verdict or `blocked` means report it and leave it.
- **Second attempt.** A green check does not show it: read the last line of the PR's Mac job with `gh run view <run id> --log --job <app job id> | grep "App tests"` (ids from `gh pr checks <n>`; skip when the `app` job was skipped). A line that says `on the second attempt` clears the PR only when the verdict block has a `second attempt: <test>: <cause>` line for each test it names. Otherwise report it and leave it.
- **Held PRs.** A title or body saying "DO NOT MERGE" or "hold" is never merged, even if green and listed. Report it as held.
- **Conflicts** (`CONFLICTING`) go back to the PR's author: merge `origin/main` in its worktree, push, and report the new head for a delta review.

## Land
1. `gh pr merge <n> --rebase --match-head-commit <full reviewed sha>`. The flag makes GitHub refuse if the head moved after the review. main gets the PR's commits with no merge commit. If GitHub answers "This branch can't be rebased" (the branch has a merge of main in it): `git fetch origin`, then `git merge-base --is-ancestor origin/main <reviewed sha>`. If that fails, main moved since the branch merged it: send it back to the author. Otherwise use `--squash` with the same `--match-head-commit`: main gets the reviewed tree as one commit. After `git fetch origin`, `git diff <reviewed sha> origin/main` must be empty; if it is not, land nothing more and report it for a fix-forward PR.
2. `gh pr view <n> --json state,mergeCommit` must say `MERGED`. Note the commit sha on main.
3. Watch the check on main for that sha: `gh run list --workflow pr-check.yml --branch main -L 3 --json databaseId,headSha,status`, then `gh run watch <id> --exit-status`.
4. **Next PR only after that run is green.** It is the gate for the combination of what just landed with what was already on main.
5. Red on main: land nothing more. Report the failing lines (`gh run view <id> --log-failed`) and send the fix to the PR's author as a new fix-forward PR. main is never force-pushed or reverted by rewriting history.

## Cleanup (each landed PR, once its main run is green)
Each command is its own call.
1. Remote branch: `git ls-remote --heads origin eng/<branch>`. If it prints a line: `git push origin --delete eng/<branch>`. Only `eng/*` branches, one per call.
2. Worktree: `git worktree list --porcelain`, find the path whose branch is `refs/heads/eng/<branch>`.
   - A `locked` line means its agent is still running: leave it and report `worktree: left (locked)`.
   - `git -C <path> status --porcelain` empty: `git worktree remove <path>`. Any line is unsaved work: leave it and report the files.
3. Local branch: `git branch -D eng/<branch>` when `git rev-parse eng/<branch>` equals the head you landed (`-d` refuses, because the rebased commits on main have new shas). A different sha means commits you did not land: leave it and report.
4. `git switch main` in the main checkout is not yours to run; the chief keeps it current with `git pull --ff-only`.

A denied command is not reworded: list it under `EXCEPTIONS:` as one command for the owner.

## Report (each PR)
`#<n> <branch> → main <sha> | reviewed head <sha7> | pr-check on PR: green | pr-check on main <run id>: green | worktree: removed / none / left (<why>)`. Then held PRs, anything left for the owner, and `EXCEPTIONS:`.
