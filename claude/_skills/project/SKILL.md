---
name: project
description: >-
  Create and maintain a distinct project or investigation folder under
  projects/<slug>/ with structured progress logging, findings, open questions,
  and per-project handoff. Use when starting a new project or investigation,
  resuming one under projects/, logging progress, or writing a project
  handover.
---

# Project Workspace and Investigation Log

Keep each multi-step project or investigation in its own directory under
`projects/<slug>/` at the workspace root so work, logs, and handovers stay
isolated across sessions and concurrent tasks.

## Relationship to repo-level handoff

- Repo-root `HANDOFF.md` and `.handoff/` (handled by `handoff` and `recall`)
  track the workspace as a whole.
- `projects/<slug>/` tracks one self-contained project or investigation. Keep
  its progress and handover inside `projects/<slug>/`; do not duplicate
  project details into repo-root `HANDOFF.md`.

## Directory layout

Use a lowercase, hyphenated `<slug>` (for example, `mail-delivery-debug` or
`dns-cutover`). Check `projects/` first so you do not create a duplicate.

Create these files in `projects/<slug>/`:

```text
projects/<slug>/
|-- README.md          # Goal, type/profile, current status, file index, key facts
|-- progress.md        # Append-only chronological log grouped by ## YYYY-MM-DD
|-- findings.md        # Living verified state, evidence, and root-cause notes
|-- open-questions.md  # Numbered unresolved questions, blockers, pending decisions
`-- HANDOFF.md         # Self-contained per-project handover to resume cold
```

Optional subdirectories (create only when actually needed):

- `scripts/` for project-specific helpers or analysis scripts
- `evidence/` for sanitized outputs, exports, or captured responses

## Profiles

### Investigation profile

When the project is an investigation (`type: investigation` in `README.md`):

- `README.md`: state the reported symptom, target system/domain, scope, and
  status (`open`, `root-cause-found`, `mitigated`, or `closed`).
- `findings.md`: separate observed facts from hypotheses:
  - **Symptoms and scope**: what failed, where, and since when.
  - **Verified facts**: confirmed outputs, timestamps, configs, and paths.
  - **Hypotheses and root cause**: label each item `confirmed`, `suspected`
    (with the check that would settle it), or `ruled out` (with why).
- Never record an untested hypothesis as confirmed root cause.

### General project profile (migration, build, audit)

- `README.md`: state the objective, target state, status, file index, and key
  facts at a glance.
- `findings.md`: record current live baseline, constraints, and verified
  inventory (or add `plan.md` alongside it if an execution plan is needed).

## Workflow

### 1. Start or resume

- **Existing project**: read `projects/<slug>/README.md`, `HANDOFF.md`, and the
  latest dated section of `progress.md` before taking action. Spot-check that
  named files or states still hold.
- **New project**: create `projects/<slug>/` with the five core files below.
  Fill in the initial goal, known context, initial questions, and first
  `Next` steps right away; do not leave placeholder stubs.

### 2. Log progress during work

- Append dated entries to `progress.md` under `## YYYY-MM-DD` as milestones,
  checks, or dead ends happen. Keep past dates intact (append only).
- Update `findings.md` and `open-questions.md` in place as facts are verified
  or resolved. Move answered questions out of `open-questions.md` into
  `findings.md` (with the decision/outcome).
- Keep the top status line in `README.md` current.
- Never write secrets, tokens, passwords, or private keys into any project
  file. Reference credential locations by path and permission mode only.

### 3. Write or update the handover

When pausing, wrapping up, or hitting a blocker, update
`projects/<slug>/HANDOFF.md` from verified state on disk (`progress.md`,
`findings.md`, `open-questions.md`, and `git status` if inside a git repo):

```markdown
<!-- handoff project=<slug> type=<investigation|project> status=<active|blocked|done> date=YYYY-MM-DD -->
# Handoff: <slug>

## Headline
One line: what this project/investigation is about and why it is paused or handed off.

## Done
- Verified work completed, artifacts created, or commits (`sha subject`).

## Dead ends
- What was tried or ruled out and why (prevents repeating failed paths).

## Open decisions
- Unresolved questions or approvals needed, referencing `open-questions.md`.

## State
- Current live state, modified files, running jobs, or uncommitted work.

## Next
1. Concrete first step runnable without asking for direction.
2. Subsequent step(s).
```

Verify `README.md` status and `open-questions.md` agree with `HANDOFF.md` before
finishing.

## Gotchas

- Check whether the workspace is a git repository and whether `projects/` is
  meant to be tracked or ignored before staging files.
- Keep `progress.md` chronological (append-only) and `findings.md` current
  (in-place), so a reader never has to guess which log entry is still true.
- Do not copy raw logs or full command dumps into `HANDOFF.md`; point to
  `findings.md`, `progress.md`, or `evidence/` paths instead.
