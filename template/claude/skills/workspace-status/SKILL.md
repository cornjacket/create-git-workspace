---
name: workspace-status
description: Operate this git-workspace — the daily status run and its rollups, the remote /schedule routine and its sources list, the morning ff-only pull, the add/delete/mute repo verbs, and starting a background child on a task, on its own branch or on main (start-work), listing runs, reading a child's question, replying, merging a branch run on request, and ending or clearing a run (runs, run-status, run-reply, run-merge, run-end, run-stop, runs-clean), and the macOS push alert that notifies when a run needs you (runs-alert-install, runs-alert-remove). Use whenever adding or removing a tracked repo, setting up or debugging the scheduled routine, running or interpreting summary.md / daily-plan-summary.md, or working out which file the generator owns.
---

# Workspace status subsystem

This repo is a **git-workspace**: a wrapper that manages the set of repos and
worktrees checked out beside it, and summarizes your activity across them.

## Before doing anything

**Read [`.workspace/status-guide.md`](../../../.workspace/status-guide.md)**
(path is relative to the workspace root) — it is the single source of truth for
this subsystem: the layout, the command surface, the repo verbs, the push/pull
daily loop, the two manual routine-setup seams, and which files are machinery,
content, or runtime. This skill deliberately does not restate it, so there is
exactly one copy to keep correct.

## The rules that matter most

- **Never hand-edit `.workspace/repos.yml`.** It is a lockfile the verbs
  (`add-repo.py` / `delete-repo.py` / `mute-repo.py` / `routine-registered.py` /
  `inject-kernel.py --opt-out|--opt-in`) maintain and
  `bootstrap.sh` replays onto a new machine.
- **Never hand-write `summary.md` or `daily-plan-summary.md`.** They are runtime
  files owned by the daily run; the next run overwrites the day.
- **A new tracked repo is not tracked until it is in the routine's `sources`.**
  The remote sandbox has no checkouts and cannot clone what was not pre-declared,
  so the run silently reads no git log for it. Add it there, then record it with
  `make routine-registered ARGS="<name>"` — until you do, `make status` exits
  non-zero and `daily-plan-summary.md` carries a banner. See §5.2 of the guide.
- **`cd` into the child repo before running any git or build command.** Never
  operate on a child from the wrapper root.
- **Work start uses a branch in its own worktree by default.** `make
  start-work` makes a `work/<task>` branch in a new worktree, so `main` only
  receives reviewed work and the main checkout stays on `main`. Add `--main`
  for a tiny edit: the child runs in the repo's main checkout, no worktree,
  at most one open on-main run per repo, and only from a clean main checkout
  on its default branch. There is no `--branch` flag.
- **Work-start worktrees are machine-local.** `add-worktree` / `remove-worktree`
  and `make start-work` (branch mode) list them in `.workspace/runs/worktrees.json`, not in
  `repos.yml`, and change no tracked wrapper file: there is nothing to commit.
  `make status` and `guard.sh` still see them. A run's record is
  `.workspace/runs/<id>/status.json` (guide §3). The turn script sets
  `finished` only when the child's report block says `Status: done`;
  anything else after a clean turn is `waiting`, a turn the usage limit
  ended is `throttled` (with the reset time), and a crash or a bad result
  is `stopped`. `make runs` and `make run-status RUN=<id>` read those
  records and never write them. `make runs ARGS=--watch` redraws the open
  runs every N seconds with mode, age flags and token counts, until Ctrl-C;
  it makes no Claude call (guide §3). `make run-reply RUN=<id> FILE=<path>` sends
  the next turn (it continues a `throttled` run too) and refuses a run that
  is still `running`.
- **The push alert (macOS).** `make runs-alert-install` loads a `launchd`
  job that checks the open runs every 3 minutes (`run_alert_interval_seconds`)
  and posts a notification when a run becomes `waiting`, `finished`,
  `stopped`, `throttled` or a `MISMATCH`, when a throttled run's reset time
  passes, or when a run passes the age limit. No Claude call. The
  first check notifies nothing. `make runs-alert-remove` unloads it and
  deletes only this workspace's plist; both are idempotent. Install it only
  when the owner asks: it changes the owner's machine (guide §3).
- **The leader merges and pushes only when the owner asks.** For a finished
  branch-mode run, `make run-merge RUN=<id>` fast-forwards the main checkout
  to the run's branch. It refuses anything that is not a fast-forward, and
  that goes back to the owner; it never rebases, resolves or pushes. Then
  `make run-end RUN=<id>` removes the worktree (dirty refused, branch kept)
  and marks the run ended. On an on-main run, `run-end` removes nothing; the run folder stays, and `make runs` hides it
  unless `ARGS=--all`. A stuck `MISMATCH` run is cleared with
  `make run-stop RUN=<id>`, which kills nothing; `ARGS=--kill` stops a
  runaway run's own turn script and `claude` by their recorded PIDs. `make runs-clean`
  only lists old ended folders until you add `ARGS=--yes`.

## Orientation

```
make status | bootstrap | guard        the checkouts
make run | run-dry | new-work | aggregate   the status pipeline
make pull                              fast-forward onto the routine's output
make add-repo|delete-repo|mute-repo ARGS="…"   membership
make add-worktree|remove-worktree ARGS="…"   a short-lived worktree, one branch per run
make start-work ARGS="<repo> <task> --title T --prompt-file F [--main]"   a background child, in its own worktree (or on main)
make runs [ARGS="--all --json" | ARGS=--watch] | run-status RUN=<id>   the open runs (or a live dashboard), or one run and its question
make run-reply RUN=<id> FILE=<path>|-   the next turn of a waiting run, in the background
make run-merge RUN=<id>                owner asked: fast-forward main to a finished branch run
make run-end | run-stop RUN=<id> [ARGS=--kill]   end a run, clear a stuck one, or stop a runaway one
make runs-clean [ARGS="--days N --yes"]   delete old ended run folders (lists only without --yes)
make runs-alert-install | runs-alert-remove | runs-alert   the macOS push alert: load, unload, or one check
make routine-registered ARGS="…" | routine-check   phase two of registration
make inject-kernel | kernel-check      the child commit kernel
make kernel-opt-out|kernel-opt-in ARGS="<name>"   skip the kernel, or stop skipping
```

`make` with no target lists everything. The scripts in `.workspace/scripts/` are
the real interface and read better for anything with arguments.

If you are here to understand *what the rollup says* rather than to run it, read
`summary.md` (retrospective, author-scoped) and `daily-plan-summary.md`
(forward-looking, workspace plan first) — §6 of the guide explains how each is
produced and why a repo can look INACTIVE while its history moved.
