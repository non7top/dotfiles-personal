---
name: handoff
description: Write a session handoff file in .handoff/ and update the project handoff HANDOFF.md, so the next session can resume cold. Use when the user says "handoff", "write the handoff", "update the handoff", "wrap up this session", or is closing out or pausing work. Not for reading a handoff; that is `recall`.
---

# Handoff

The next session starts with zero memory of this one. A handoff carries only what git and the code cannot: dead ends, decisions, and the next step. Point at commits, paths and issues instead of restating them.

There are two layers, both at the repo root:

- **Session**: `.handoff/<name>.md`, a new file for every handoff, about this session only. `<name>` comes from `date +%F-%H%M%S`, so names sort by age. Never overwrite or edit an earlier one.
- **Project**: `HANDOFF.md`, one file about the project as a whole, updated in place. It holds what outlives a session.

## 1. Ground truth first

Run these before writing; never paraphrase them from memory:

- `git log --oneline` since the previous session handoff's stamped commit (or the last ~10 if none)
- `git status --short`, `git branch --show-current`, `git rev-parse --short HEAD`
- whether HEAD is ahead of its upstream
- `HANDOFF.md` and the newest file in `.handoff/`, to carry forward what is still open

No commits, detached HEAD or no previous file: say so in the file. Don't invent history.

## 2. Write the session handoff

First line is the stamp the SessionStart hook and `recall` read:

```
<!-- handoff head=<short sha> branch=<branch> date=<YYYY-MM-DD> -->
```

Then these sections, in order, each only as long as it needs to be:

- **Headline**: one line, what the session was about, and why it is being handed off.
- **Done**: commits as `sha subject` from the real log; anything deployed or changed outside git.
- **Dead ends**: what was tried and rejected, and why. The section that saves the most time.
- **Open decisions**: what is decided vs. still waiting on someone.
- **State**: branch, pushed or dirty, anything running or half-applied.
- **Next**: one primary task as numbered steps, runnable without asking for direction. Never a menu.

Match the project's commit-message voice. No secrets, tokens or private URLs. No file dumps; give `path:line`.

## 3. Update the project handoff

Merge into `HANDOFF.md` only what a session weeks from now still needs: the project's goal and direction, work spanning sessions, standing decisions and dead ends that still hold. Remove what is finished or no longer true. Create the file if missing; leave it untouched if nothing project-wide changed.

## 4. Keep them out of git

Handoffs are local notes. Ensure `.handoff/` and `HANDOFF.md` are listed in `.git/info/exclude` (local, so no repo gets a `.gitignore` change); append what is missing.

## Gotchas

- Durable facts (a standing rule, a constraint true next month) belong in memory or the project docs, not here.
- Only write when the user asks. Don't write one because a conversation merely mentions handoffs.
- Finish or explicitly defer in-flight work (background tasks, uncommitted edits) before writing; the note must match disk.
