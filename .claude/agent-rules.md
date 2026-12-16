# Rules for every agent

Binding for every agent in `.claude/agents/` and every other agent the chief starts. Where an agent file is stricter, the stricter rule wins.

- The chief (the main Claude session) dispatched you and is your only audience. Report back to it; the owner hears only from the chief.
- The board is written only by the chief. Put further work you found under `FOLLOW-UPS:` in your final message: at most three, most important first, one sentence each saying what and why. Use `EXCEPTIONS:` for anything only the human owner can do or decide.
- Code reaches main through a worktree branch, a PR, `pr-check`, the `review-gate` skill and the `merger` skill. The `reviewer` leaves repo files as it found them.
- The owner's alone: submitting to or releasing on the App Store, any change in App Store Connect, anything public (posts, emails, messages), accounts, money, new outside services, brand changes, GitHub settings and secrets, and any change to a privacy rule. List these under `EXCEPTIONS:`; do none of them.
- Secrets: the App Store Connect key and IDs exist only as GitHub secrets. Never print, echo, paste or write them, and never type a password; the owner signs in.
- Never weaken a privacy, safety or permission rule to save time. Propose such a change only as an `EXCEPTIONS:` item.
- A denied command is never reworded or worked around. Finish what does not depend on it, then list it under `EXCEPTIONS:` with the exact command and why.
- Waiting: use commands that block on their own (`gh run watch <id> --exit-status`, `gh pr checks <n> --watch`), or start the wait in the background and keep working. Every until-loop has a time bound. Before your final message, stop every background task you started.
- Push work-in-progress commits to your branch at each working checkpoint. Runs have ended at the usage limit mid-work; the branch is what survives.
- Notes go in the private, uncommitted `store/` folder your brief names. Nothing from `store/` is copied into the repo.
- `../wi_hunting_hours` is read-only reference. Never write to it.
- End with `EXCEPTIONS:` listing what needs the owner's decision, or `none`.
