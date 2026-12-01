# Workspace guide — {{WORKSPACE_NAME}}

<!--
  MACHINERY: written and overwritten by create-git-workspace on every update.sh.
  Local edits are lost. To change it, edit template/workspace/status-guide.md in
  the generator and re-run update.sh.

  This file is the REFERENCE half of a kernel-plus-guide split. The hard rules —
  the ones that would be too late if they loaded on demand — live in the managed
  block of CLAUDE.md, which is always in context. Everything here is the
  procedure, the mechanics, and the why: read it while doing the thing, not
  before every conversation.
-->

Operating reference for this workspace: how the daily status run works, how to
set up the parts the generator cannot install for you, and what each verb does.
The `workspace-status` skill points here; so does `CLAUDE.md`. Read it when you
are wiring up the routine, adding or removing a repo, or trying to work out why
the rollup says what it says.

## 1. What this repo is

A **git-workspace**: a wrapper that manages a *set* of other repos and worktrees
checked out beside it. It does not edit their contents — you do that from inside
the owning repo. Machinery lives in a hidden `.workspace/` directory; an
allowlist `.gitignore` tracks only that machinery and ignores every managed
child, so the wrapper can never accidentally swallow one.

```
{{WORKSPACE_NAME}}/
├── CLAUDE.md              always-on kernel (managed block) + your own directives
├── README.md              the human front door + daily dashboard links
├── Makefile               visible command surface: make status | run | pull | …
├── .gitignore             allowlist: tracks the machinery, ignores the children
├── summary.md             RUNTIME: retrospective rollup, newest day first
├── daily-plan-summary.md  RUNTIME: forward-looking plans, workspace plan first
├── .claude/skills/        on-demand skills: workspace-status, task-system
├── .github/workflows/     auto-merge-status.yml, claude.yml
├── .workspace/            the control plane (hidden)
│   ├── config.yml         identity: name · git_author · generator_version
│   ├── repos.yml          membership lockfile — written by the verbs, not by you
│   ├── status-guide.md    this file
│   ├── project/           the workspace's OWN task-system (triage — §8) + status/
│   ├── plans/             per-developer daily plans, one dir per repo
│   │   └── _workspace/    the workspace's own forward-looking plan
│   ├── prompts/           the summariser prompts the run feeds to `claude -p`
│   ├── scripts/           every verb (§2)
│   ├── templates/         the commit kernel injected into child repos (§7)
│   ├── state/             runtime: state.json (the commit window)
│   └── runs/              MACHINE-LOCAL, ignored: one folder per background
│                          child run, and worktrees.json (open work-start worktrees)
└── <child repos>/         managed checkouts — ignored by git
```

Two checkout kinds are declared in `repos.yml`: **standard** (a normal clone) and
**worktree** (a linked worktree; `parent_repo_path` names the repo it hangs off).
A worktree's `.git` is a **file**, not a directory — test `[ -e <path>/.git ]`,
never `[ -d ... ]`, or every worktree silently disappears from your loop.

A **work-start worktree** (`add-worktree.py`, `start-work.py` in branch mode) is the
exception: it is not in `repos.yml`. It is listed in the machine-local
`.workspace/runs/worktrees.json`, because its branch and run exist only on the
machine that made it. `make status` and `guard.sh` read that list too.
`bootstrap.sh`, the daily run, the routine gate, `sources` and the README
roster do not.

## 2. Command surface

`make` is the visible surface; the scripts under `.workspace/scripts/` are the
real interface and read better for anything with arguments.

| Command | Script | What it does |
|---|---|---|
| `make status` | `status.py` | branch + **uncommitted and unpushed** work for every managed checkout, and for the workspace itself, plus any repo missing from the routine's `sources` (§5.2). `ARGS="--all"` also sweeps unregistered checkouts; `-v` lists each finding. A work-start worktree's branch with no upstream is a **note**, not pending work (§3) |
| `make bootstrap` | `bootstrap.sh` | replay `repos.yml` onto this machine: clone every `standard` repo, `git worktree add` every `worktree`. Idempotent |
| `make guard` | `guard.sh` | fail if a child repo, a `.git` dir, or a worktree `.git` pointer was staged into the wrapper index |
| `make hook` | `install-hooks.sh` | install `guard.sh` as this clone's pre-commit hook (`hook-check` reports status; `--uninstall` removes it) |
| `make readme` | `render-readme.py` | refresh `README.md`'s roster block from `repos.yml` + `config.yml` (`readme-check` reports staleness) |
| `make replan` | `replan.sh` | redraft every daily plan from task state — the workspace's, plus one per enabled repo that has a task-system. **No model calls**; **draft-only**, it writes and stops. `ARGS="--repo NAME"` for one, `--date` for another day |
| `make new-work` | `new-work.py` | what *you* committed per repo since the last run |
| `make run` | `run.py` | the daily run: summarize → aggregate → advance state, via `claude -p` |
| `make run-dry` | `run.py --dry-run` | the same pipeline with no LLM calls — deterministic placeholders |
| `make aggregate` | `aggregate-plans.py` | rebuild `daily-plan-summary.md` from `.workspace/daily-plans/` |
| `make pull` | `pull.sh` | the morning trigger (§4) |
| `make routine-registered` | `routine-registered.py` | record that a repo is now in the routine's `sources` (§5.2). `ARGS="<name>"`, `--all`, or `--unset` |
| `make routine-check` | `routine-registered.py --check` | list the repos whose registration is still outstanding |
| `make inject-kernel` | `inject-kernel.py --all` | refresh the commit kernel in every tracked repo (§7) |
| `make kernel-check` | `inject-kernel.py --check` | report stale/missing kernels without writing. Repos with `inject_kernel: false` are not reported |
| `make kernel-opt-out` | `inject-kernel.py --opt-out` | record `inject_kernel: false`, so the kernel is never injected into the repo (§7.1). `ARGS="<name>…"` |
| `make kernel-opt-in` | `inject-kernel.py --opt-in` | clear the opt-out, then inject (§7.1). `ARGS="<name>…"` |
| `make runs` | `runs.py list` | one line per open work-start run: run ID, repo, task, title, state, turn, age, live PID (§3). `ARGS="--all"` adds ended runs; `ARGS="--json"` for scripts; `ARGS="--watch"` redraws a dashboard every N seconds until Ctrl-C. Read-only |
| `make run-status` | `runs.py show` | one run's whole record, its question or result, and its turn files. `RUN=<id>`; `ARGS="--json"`. Read-only |
| `make run-reply` | `run-reply.py` | send a reply as the run's next turn, in the background. `RUN=<id> FILE=<path>`, or `FILE=-` for stdin |
| `make run-merge` | `run-merge.py` | **only when you ask:** fast-forward the main checkout to a finished branch-mode run's branch. Refuses anything that is not a fast-forward. Never pushes; does not end the run (§3). `RUN=<id>` |
| `make run-end` | `run-end.py` | end a run and mark it ended; the run folder stays. A branch-mode run's worktree is removed (branch kept); an on-main run removes nothing (§3). `RUN=<id>` |
| `make run-stop` | `run-stop.py` | clear a stuck `MISMATCH` run to `stopped`, only when no process of the run is alive. Kills nothing. With `ARGS=--kill`, first stops a running run's turn script and `claude`, by the PIDs in `status.json`. `RUN=<id>` |
| `make runs-clean` | `runs-clean.py` | list ended run folders past the retention period; `ARGS="--yes"` deletes them. `ARGS="--days N"` overrides the period |
| `make runs-alert` | `runs-alert.py check` | check the open runs once and post a macOS notification for each change since the last check (§3). What the push alert's `launchd` job runs |
| `make runs-alert-install` | `runs-alert.py install` | write and load this workspace's push-alert `launchd` job (macOS, §3). Idempotent; re-run after an interval change |
| `make runs-alert-remove` | `runs-alert.py remove` | unload the push-alert job and delete its plist. Only this workspace's |
| — | `sync.py` | report which repos are readable. Read-only; it never clones |
| — | `daily.sh` | the scheduled REMOTE routine's entry point (§4) |
| — | `lib.sh`, `_status_lib.py`, `_repos_edit.py`, `_runs_lib.py`, `_runs_reader.py`, `_runs_tokens.py`, `_instructions_lib.py` | shared helpers, not run directly |

**The pre-commit hook is per-clone.** Git does not track `.git/hooks/`, so a
workspace cloned onto a second machine arrives without it — run `make hook`
there. It refuses to overwrite (or remove) a pre-commit hook it did not write;
`--force` overrides, or chain it from your own hook with
`.workspace/scripts/guard.sh || exit 1`.

## 3. Membership: the repo verbs

**Never hand-edit `.workspace/repos.yml`.** It is a lockfile the verbs maintain,
and `bootstrap.sh` replays it onto a fresh machine. The verbs edit it as *text*,
so its comments and ordering survive.

- **`add-repo.py <url> [--name N] [--branch B] [--priority N] [--no-kernel]`**
  — clone it, register it, seed its plan slot, and inject the commit kernel into
  the child's `CLAUDE.md`. `--no-kernel` registers it with `inject_kernel:
  false` instead, and nothing goes into its `CLAUDE.md` (§7). It clones *before* writing the entry, so a bad URL leaves the
  registry untouched. It prints two follow-ups: commit the kernel from inside the
  child repo, and **add the repo to the routine's `sources`** (§5.2).

  **Re-running it is a reconcile, not an error.** Over an already-registered repo
  it back-fills whatever is missing — an absent `routine_registered` flag, a
  deleted plan slot, a stale kernel — and writes nothing when nothing is missing.
  It refuses only to *repoint* an entry: a different `url` or `--path` under a
  name already in the lockfile is a re-registration, so use `delete-repo
  --keep-checkout` and add it again.
- **`inject-kernel.py <name>… --opt-out`** — record `inject_kernel: false` on
  a registered repo. **`--opt-in`** records `true` and injects (§7).
- **`routine-registered.py <name>…`** — record phase two of registration (§5.2).
  `--all` after one bulk edit of `sources`, `--unset` to reverse it, `--check` to
  list what is outstanding. The only writer of a `true`.
- **`delete-repo.py <name>`** — unregister and remove the checkout. It **refuses**
  a dirty tree, an unpushed branch, a branch with *no* upstream, a stash, or a
  detached HEAD — and reports every reason at once rather than one per run.
  `--keep-checkout` unregisters without touching disk.
- **`mute-repo.py <name>`** — two flavors of quiet:
  `report_inactivity: false` (default: stays tracked, just stops appearing on
  days it did not move) and `--skip`, which sets `enabled: false` and drops it
  from the run entirely. `--unmute` restores both.
- **`add-worktree.py <repo> <branch> [--base REF]`** — make a **short-lived**
  worktree of a registered `type: standard` repo, on a **new** branch, and list
  it in the machine-local `.workspace/runs/worktrees.json` with
  `parent_repo_path`. It changes **no tracked wrapper file**: not `repos.yml`,
  not the README roster. One branch per run: an existing branch is refused. The
  entry name and path default to `<repo>-<branch>`, with `/` made `-`
  (`work/31` → `alpha-work-31`), on the workspace floor. Because the entry is
  not in `repos.yml`, the daily run never sees it: no `UNAVAILABLE` row
  remotely, no `routine_registered` debt, no second copy of the branch's history
  in the rollup, and no `bootstrap.sh` error on another machine. Its work
  reaches the rollup once, under the parent, after the merge. `make status` and
  `guard.sh` still cover it.
- **`remove-worktree.py <name>`** — `git worktree remove` from the parent, then
  drop the entry from the local list. It **refuses** a dirty worktree. It
  **keeps the branch**: the commits live in the parent repo, so nothing
  committed is lost. If the folder is already gone, it drops only the entry. It
  handles only work-start worktrees; a `type: worktree` entry in `repos.yml`
  goes through `delete-repo.py`. The run's record stays. For a `type: worktree`
  entry in `repos.yml`, `bootstrap.sh` replays it only if the branch exists
  locally or on the remote; if not, it prints an `ERROR` line and goes on.
- **`start-work.py <repo> <task> --title T --prompt-file F [--base REF | --main]`**
  — start a background child session on one task (`make start-work`). It
  returns at once, and it changes no tracked wrapper file, so there is nothing
  to commit. The leader passes the task's title with `--title`; the launch
  does not look it up. There are two modes; `status.json` records which one
  as `mode`:

  | Mode | Where the child runs | Use it for |
  |---|---|---|
  | **branch** (the default) | a new `work/<task>` branch in its own worktree. The main checkout stays on `main` | most work. `main` only receives reviewed work, merged when you are ready; an unwanted run costs a deleted branch, not a revert |
  | **on-main** (`--main`) | the repo's main checkout, on its default branch (the `repos.yml` entry's `branch`, default `main`). No worktree, no local-list entry | tiny edits. The push is your gate |

  Branch mode needs no flag. There is no `--branch` flag: it is refused as
  an unknown argument.

  **The limit on open runs.** At most `run_max_open` runs (`config.yml`,
  default 2) are open at once, across all repos. A run is open until
  `make run-end` ends it, in any state (`running`, `waiting`, `finished`,
  `stopped`, `throttled`). At the limit, either mode refuses before it makes anything: it
  lists the open runs and names `make run-end`. There is no queue and no
  override flag. A run folder with an unreadable `status.json` counts as
  open.

  An on-main start **refuses**, before it makes anything:
  - a second on-main run of the same repo while one is open (not ended). At
    most one on-main run per repo is open at a time. A branch-mode run of the
    same repo may run beside it, in its own worktree;
  - a run folder of the repo with an unreadable `status.json`, which may be
    an open on-main run;
  - a dirty main checkout, or one that is not on its default branch;
  - `--base`, which only goes with branch mode.

  In order:
  1. Branch mode only: `add-worktree.py <repo> work/<task> --run <id>`:
     worktree `<repo>-work-<task>`, listed with the run's ID. On-main, the
     child's folder is the main checkout.
  2. The run directory `.workspace/runs/<date>-<repo>-<task>/`, with the prompt
     as `turns/1.prompt.md`. It is machine-local and ignored by the wrapper.
  3. `settings.json`: the parent instruction files of the child's folder as
     `claudeMdExcludes`, and `permissions.deny` rules that refuse `git push`,
     `git -C <path> push` and `gh pr merge`: the push and the merge are your
     gate. The rules are a guard, not a sandbox. It holds no hooks, so the
     child's own hooks run as usual.
  4. A new session ID in `status.json`, before turn 1 starts.
  5. `run-turn.py` for turn 1, detached, so it outlives your shell.

  `run-turn.py` runs `claude -p --session-id <id> -n child:<repo>:<task>
  --permission-mode auto --output-format json --settings <run>/settings.json
  --add-dir <run>` from the child's folder (the worktree, or the main
  checkout on-main), with stdout in `turns/<n>.json` and
  stderr in `turns/<n>.stderr`. It records the turn in `status.json`: `running`
  and the PID at the start; the exit code, the result file and `pid: null` at
  the exit. The state at the exit:

  | Turn exit | State |
  |---|---|
  | the Claude usage limit ended the turn (any exit code) | `throttled` |
  | non-zero (a crash, `kill <pid>`), or an empty or non-JSON result | `stopped` |
  | clean, report block `Status: done` | `finished` |
  | clean, `Status: blocked` or `needs-decision` | `waiting` |
  | clean, no report block, or another value | `waiting` |

  The report block is read from the `result` text in `turns/<n>.json`, the
  child's last message: the last heading that holds "report", then its first
  `Status:` line. The turn script is the only writer of this state; there is
  no `Stop` hook. It writes the state and the exit record together, after
  the process exits, so `waiting` or `finished` always means the turn is over.

  **Throttled.** When the subscription's usage limit ends a turn, the
  result JSON carries `api_error: "usage_limit_reached"` and a text such as
  `You've hit your 5-hour limit · resets 5pm (America/Los_Angeles)`. The
  turn script then writes `throttled`, and `throttled_until`: the reset
  time in UTC, or `null` when the text gives none. Nothing continues the
  run by itself. After the reset, continue it with `make run-reply`. Other
  API errors (overloaded, login expired) stay `stopped`.

  While a branch-mode run is open, its branch has no upstream. `make status` shows that as
  `run branch not pushed (note)`, in the parent's row and in every worktree
  row of that parent (they share branches), and does not exit non-zero for it.
  After `make run-end` (or `remove-worktree`), the kept branch is ordinary
  unpushed work again, until you merge or delete it.
- **Run status and replies** (`runs.py`, `run-reply.py`). The record is
  each run's `status.json`. `claude agents --json` is a live view only: it
  lists a run only while a turn runs. The reader matches an entry on the
  run's session ID and adds "running now" and the PID.
  - `make runs` lists every open run folder, including runs whose turn has
    ended. Ended runs (see **End of a run** below) are hidden, with a count;
    `ARGS="--all"` shows them, with the state `<state>/ended`.
    `ARGS="--json"` prints the same data for a script; `--no-live` skips
    `claude agents`.
  - `make runs ARGS=--watch` is the **watch view**: the same reader, redrawn
    every N seconds until Ctrl-C. It makes no Claude call. One line per open
    run: repo, task, title, state, mode (`main` or `branch`), turn, age,
    tokens, and a flag.
    - **FLAG:** `over <N>m` for a `running` or `waiting` run older than the
      age limit (a hung child, or a question nobody answered); `MISMATCH`
      as in `make runs`; `new` for a `finished` run younger than the recent
      window; `limit reset` for a `throttled` run whose reset time has
      passed. An older `finished` run is dimmed. The AGE column carries the
      same information, so color is an aid only. `NO_COLOR`, or output that
      is not a terminal, gives plain text.
    - **TOKENS:** `in/out` for a `waiting`, `finished`, `stopped` or
      `throttled` run,
      summed by a script from the run's session transcript under
      `~/.claude/projects/` (`$CLAUDE_CONFIG_DIR` if set), subagents
      included. `in` counts cache reads, so a long session shows millions.
      `-` when no transcript is found.
    - **Settings,** each in `.workspace/config.yml`, with its default:
      `run_watch_interval_seconds` (10), `run_age_limit_minutes` (60),
      `run_recent_minutes` (120). `ARGS="--watch --interval N"` overrides the
      interval for one call; `--count N` stops after N redraws.
  - `make run-status RUN=<id>` prints the whole record, the live PID, and the
    paths of every turn file. For a `waiting` run it prints the last turn's
    `result` text: the child's question. For a `finished` run it prints the
    final result. For a `throttled` run it prints the reset time and the
    limit message. In `make runs` and the watch view, the STATE of a
    throttled run reads `throttled until <time>` (`unknown` when the
    message gave none).
  - `make run-reply RUN=<id> FILE=<reply.md>` writes the file as
    `turns/<n+1>.prompt.md` and starts turn `n+1` in the background:
    `run-turn.py --resume`, so `claude -p -r <session_id>` from the same
    folder with the same `settings.json`. It returns at once. Pass the
    reply as a file, or `FILE=-` to read stdin. A make variable cannot carry
    multi-line text with quotes or `$` safely.
  - `make run-reply` takes a `throttled` run like a `waiting` one: that is
    how you continue it after the reset.
  - `make run-reply` **refuses** a `running` run, an ended run, a run whose
    worktree is gone, an empty reply, or no `claude` on `PATH`. It exits non-zero and
    starts nothing. It checks and starts under a per-run lock, so two turns
    never run on one session.
  - **Mismatch.** A record that says `running` while no live `claude`
    process matches (no `claude agents` entry, and the recorded PID is gone)
    shows as `MISMATCH`. Only a turn script killed with `kill -9` leaves
    this. `make run-reply` refuses the run. `make run-stop RUN=<id>` clears
    it (below). A `running` record with no PID yet, written in the last 30 s, shows as
    `starting` instead: the turn script has not recorded the PID yet.
  - With no `claude` on `PATH`, the verbs still read the records. They say
    the live view is unavailable, and check the recorded PID instead.
- **The push alert** (`runs-alert.py`, macOS). A `launchd` job checks the
  open runs every 3 minutes and posts a desktop notification when one needs
  you. It uses the reader behind `make runs`, without `claude agents`. It
  makes no Claude call and spends no tokens.
  - **It notifies when:** a run becomes `waiting`, `finished` or `stopped`
    (a second `waiting` after a reply notifies again); a run becomes a
    `MISMATCH`; a `running` or `waiting` run passes `run_age_limit_minutes`
    (once per crossing); a run becomes `throttled` ("throttled until
    <time>"), and once more when that time passes ("limit reset: continue
    with make run-reply"). Each notification names the workspace, the repo,
    the task title and the new state. Ending a run notifies nothing.
  - **It remembers** what it saw in `.workspace/runs/.alert-seen.json`
    (machine-local). The first check, and the check at install, record the
    open runs and notify nothing, so an install does not replay old results.
    With no open run, a check posts nothing.
  - **Install:** `make runs-alert-install`. It writes
    `~/Library/LaunchAgents/com.git-workspace.<name>.runs-alert.plist` and
    loads it with `launchctl bootstrap gui/<uid>`. The plist names the
    Python that ran the install, by absolute path: re-run the install after
    you move the workspace or remove that Python. A second install with
    nothing changed does nothing.
  - **Remove:** `make runs-alert-remove`. It runs `launchctl bootout` and
    deletes this workspace's plist only.
  - **Interval:** `run_alert_interval_seconds` in `.workspace/config.yml`
    (default 180, at least 10). Re-run the install after a change. `launchd`
    does not run the job while the machine sleeps; it runs once on wake.
  - **Log:** every notification and every error goes to
    `.workspace/runs/.alert.log`, so a missed banner is not lost. macOS
    shows the banner as from Script Editor, and a click on it does nothing.
  - `make runs-alert` runs one check by hand.
- **End of a run** (`run-merge.py`, `run-end.py`, `run-stop.py`,
  `runs-clean.py`). A branch-mode child commits on its own branch; an
  on-main child commits on the default branch. Nothing here pushes: a push
  happens only when you ask for it.
  - `make run-merge RUN=<id>` fast-forwards the main checkout to a
    branch-mode run's branch: `git merge --ff-only work/<task>`. **The leader
    runs it only when you ask**, the same as a push. It **refuses**, and
    changes nothing, unless the run is `finished` (not `running`, not a
    `MISMATCH`), its worktree is clean, the main checkout is clean and on its
    default branch, and no on-main run of the repo is `running`. It refuses an
    on-main run and an ended run. If the merge is not a fast-forward, it
    refuses and says so: it never rebases, never resolves a conflict, never
    makes a merge commit, and never pushes. That case goes back to you. It
    does not end the run; run `make run-end` next.
  - `make run-end RUN=<id>` ends a run and sets `ended_at` in `status.json`.
    For an **on-main** run it removes nothing: the main checkout stays as it
    is. For a **branch-mode** run, after the merge, it removes the run's
    worktree through `remove-worktree.py` first. It **refuses** a `running`
    run (a `MISMATCH` too) and a dirty worktree, and then marks nothing. It
    keeps the branch and does not check for a merge.
    It keeps the run folder: the turn prompts and replies are the only record
    of what each turn was told and answered. It changes no tracked wrapper
    file. A second `run-end` on an ended run does nothing.
  - **Ended is a field, not a state.** `state` still says how the last turn
    ended (`finished`, `waiting`, `stopped` or `throttled`); `ended_at` says the run is
    over. A record written before `ended_at` existed (schema 1) reads as not
    ended. A record written before `mode` existed (schema 1 or 3) reads as a
    branch-mode run.
  - `make run-stop RUN=<id>` clears a stuck `MISMATCH`: it writes `stopped`
    and `pid: null`; `exit_code` stays null, because it is not known. It
    **refuses** unless the reader shows a `MISMATCH` and no process of the
    run is alive: no command line holds the session ID, and no `run-turn.py
    --run <id>` runs. It never kills a process. After it, reply or end the
    run.
  - `make run-stop RUN=<id> ARGS=--kill` stops a runaway `running` run. It
    sends SIGTERM to the run's turn script and its `claude`, found by the
    PIDs `status.json` records (`turn_pid`, `pid`), never by a name. After
    10 seconds (`--wait`) it sends SIGKILL to any that still live. Then it
    writes `stopped` and null PIDs. Other processes the child started are
    not touched. A record written before schema 5 has no `turn_pid`; then
    only `claude` is signalled, and the turn script records the exit.
  - `make runs-clean` lists the ended run folders whose `ended_at` is older
    than the retention period, and deletes nothing. `ARGS="--yes"` deletes
    them. It never deletes an open run, an unreadable record, or a run a
    listed worktree still names. The period is `ARGS="--days N"`, else
    `run_retention_days` in `.workspace/config.yml`, else 30 days. `0` means
    every ended run.

`repos.yml` entries also carry `priority`, which orders the "At a glance" table
in `daily-plan-summary.md`, and `description` — one line of "what is this repo",
seeded at registration and shown in `README.md`'s roster. Three sources, best
first: `add-repo --description "…"`; the repo's own **GitHub description** via
`gh repo view` (the one field a human already wrote *as* a one-liner); then the
first prose paragraph of its `README.md`/`CLAUDE.md`, which is a guess. No `gh`,
not GitHub, or no description set simply falls through.

It is **stored, not re-derived**: a render stays stable when a child edits its
README, still works for a repo that is registered but not checked out here, and
a bad guess is fixed by editing that one line.

### The README roster

`README.md` is a **hybrid**, like `CLAUDE.md`: everything outside the
`git-workspace-roster` markers is yours, and the block between them is generated
from `repos.yml` + `config.yml`. It lists every tracked repo with its
description, path, and whether it is muted, skipped, or not checked out on this
machine; links the deliverables; and reports the scheduled routine.

All three verbs refresh it, so it cannot drift from the registry — a roster you
have to remember to update is one that is wrong. `make readme` refreshes it by
hand (after a `routine_url` change, or a `repos.yml` you edited despite the
warnings), and `update.sh` back-fills the block into a workspace stamped before
it existed.

It deliberately shows **no branch column**: a branch is mutable and, for a
worktree, per-checkout — a value copied from the registry would drift into a
lie. Use `make status` for the live answer.

## 4. The daily loop — push up, pull down

```
 YOU (local)                        THE ROUTINE (remote, Claude /schedule)
 ───────────                        ──────────────────────────────────────
 edit plans; add/mute repos
 commit + push the workspace ─────▶ read plans + author-filtered git logs,
                                    run claude -p per repo, then polish,
                                    write summary.md + daily-plan-summary.md,
                                    push auto/status-DATE → auto-merge → main
 morning:
 make pull  (ff-only)     ◀──────── the aggregates are now on remote main
```

### The push side — `daily.sh`

The routine cannot commit to `main` directly: the GitHub App identity it runs
under is blocked from pushing to the default branch, and the error it produces is
a misleading "non-fast-forward". So `daily.sh` pushes a dated side branch
`auto/status-YYYY-MM-DD`, and `.github/workflows/auto-merge-status.yml`
fast-forwards that onto `main` and deletes it.

`daily.sh` commits **explicit paths only** — `summary.md`,
`daily-plan-summary.md`, and `.workspace/state/` — never `git add -A`. Your
plans, your `repos.yml`, and any in-progress edit stay exactly where you left
them.

Keep the fast-forward clean by pushing your own workspace edits *before* the
routine runs, so remote `main` is your commits with the rollup on top.

### The pull side — `pull.sh`

`make pull` fast-forwards this workspace onto whatever the routine landed. It is
**`--ff-only`**: it advances cleanly or it declines and tells you why. It never
merges, rebases, or forces — an unattended job that resolves history is one that
eventually destroys something at 6am.

| Exit | Meaning |
|---|---|
| 0 | up to date, or fast-forwarded |
| 1 | declined — you are ahead or diverged; it names which, and the fix |
| 2 | misconfigured — no origin, detached HEAD, or origin unreachable |

The split matters for automation: a trigger can alert on **2** (something is
broken) without nagging you about **1** (you simply have unpushed work).
`--bootstrap` also clones any repo you registered from another machine;
`--quiet` suits an unattended run.

Pick **one** trigger — the script ships, the wiring is yours:

**cron** (weekdays at 08:00)
```cron
0 8 * * 1-5 cd /path/to/{{WORKSPACE_NAME}} && .workspace/scripts/pull.sh --quiet >> /tmp/workspace-pull.log 2>&1
```

**macOS launchd** — `~/Library/LaunchAgents/com.you.workspace-pull.plist`, then
`launchctl load` it. Preferred over cron on a laptop: launchd runs the job when
the machine wakes; cron silently skips it if you were asleep at 08:00.
```xml
<dict>
  <key>Label</key><string>com.you.workspace-pull</string>
  <key>ProgramArguments</key>
  <array>
    <string>/path/to/{{WORKSPACE_NAME}}/.workspace/scripts/pull.sh</string>
    <string>--quiet</string>
  </array>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>8</integer></dict>
</dict>
```

**Claude Code SessionStart hook** — pulls whenever you start working here, which
matches the real trigger (you sitting down) better than a clock does. In
`.claude/settings.json`:
```json
{"hooks": {"SessionStart": [{"hooks": [
  {"type": "command", "command": ".workspace/scripts/pull.sh --quiet", "timeout": 30}
]}]}}
```

## 5. Setting up the routine — the two manual seams

The generator emits every piece of machinery, but the remote routine is **not
self-installing**. Two steps are yours, and the run is silently useless without
them.

### 5.1 Create the `/schedule` routine and point it at `daily.sh`

A one-time interactive step in the Claude app: create a scheduled routine whose
working repo is *this* workspace and whose instruction is to run
`.workspace/scripts/daily.sh`. There is no API-free way for `setup.sh` to do this
— it has no session to create the routine in.

Give it a daily schedule that lands *before* your morning pull, so `make pull`
has something to fast-forward onto.

### 5.2 Add every tracked repo to the routine's `sources`

The remote sandbox has none of your checkouts, and its egress proxy blocks
cloning anything not pre-declared. So every repo in `repos.yml` must also appear
in the routine's `sources` (the pre-clone list) or the run **cannot read its git
log** — it reports the repo as unreadable and moves on. The failure is silent:
the run does not fail, it quietly omits that repo from the rollup.

Update the routine's `sources` by sending back the **entire** job config with the
new `{"git_repository": {"url": "https://github.com/<owner>/<repo>"}}` appended —
do not rely on partial-merge semantics, which can drop the fields you omit.

Then **record it**, because a printed reminder scrolls away:

```
make routine-registered ARGS="<name>"     # or --all after one bulk edit
```

That sets `routine_registered: true` on the entry in `repos.yml` — the lockfile
`bootstrap.sh` replays, so the state survives a fresh clone on another machine.
Until it is set (and **absent counts as unset**), two projections of that one
field keep the debt visible:

- `make status` reports `routine not registered` and **exits non-zero**, exactly
  as it does for unpushed work. This is the enforcement; there is no second copy
  to reconcile, and no task to remember to close.
- `daily-plan-summary.md` opens with a banner naming every repo still
  outstanding — that file is what actually gets read each morning.

Both are recomputed on every run, and `routine-registered.py` is the only writer.
So the flag is never hand-edited, and the two renderings cannot disagree with it
— both ask `_status_lib.routine_pending()`, which is the single answer to "is
anything outstanding?"

**A workspace with no routine at all reports nothing here.** If `routine_url` is
unset in `config.yml`, there is no phase two to complete, so no repo is
outstanding and `make status` stays green. That is a supported configuration —
a personal workspace whose repos should never enter a remote run is the obvious
case — not an unfinished setup. Add a `routine_url` later and every repo's
registration reappears immediately, because nothing is stored.

For the same reason `make routine-registered` **refuses** to set the flag in a
workspace with no routine: `true` would assert membership of a `sources` list
that does not exist. `--unset` is still allowed, since clearing a flag claims
nothing.

Skip this step only if you run the pipeline locally (`make run`) and never
remotely.

### 5.3 Optional: the `@claude` workflow secret

`.github/workflows/claude.yml` lets you mention `@claude` on issues and PRs in
*this* repo. It needs a `CLAUDE_CODE_OAUTH_TOKEN` repository secret. The daily
routine does **not** need it — `auto-merge-status.yml` runs on the default
`GITHUB_TOKEN`.

## 6. Who writes what

Three classes plus a hybrid, and the boundary is what keeps regeneration safe:

- **machinery** — `.workspace/scripts/`, `.workspace/prompts/`,
  `.workspace/templates/`, this guide, the `workspace-status` skill,
  `.github/workflows/`, `.gitignore`, `Makefile`. The generator overwrites all of
  it on `update.sh`; edits are lost.
- **content** — `.workspace/repos.yml`, `.workspace/config.yml`,
  `.workspace/daily-plans/**`, your tasks. Created if missing, never overwritten.
- **runtime** — `summary.md`, `daily-plan-summary.md`, `.workspace/state/`. The
  daily run owns them. They are committed (they are the durable record), but
  `setup.sh` and `update.sh` never touch them, so a regeneration can never race
  the routine.
- **hybrid** — `CLAUDE.md` and `README.md`: a generated block inside a file you
  own. The generator rewrites only what is between the markers
  (`git-workspace` / `git-workspace-roster`); every other byte is yours and
  survives every update.

### The rollup is author-scoped

Every git read filters `--author` against `git_author` in `.workspace/config.yml`,
so the summary shows **only your own commits**. A repo a teammate advanced reads
as INACTIVE *for you*, while `state.json` still tracks the real HEAD so tomorrow's
window stays correct. ACTIVE means "you committed", not "the repo moved".

This is why the run **hard-fails** on an unresolved `git_author`: a wrong one
produces a plausible-looking empty rollup instead of an error, which is the worst
kind of failure. If setup could not resolve your email it wrote a placeholder and
warned; fix it in `config.yml` before the first run.

### `summary.md` is not `.workspace/project/status/`

Two different artifacts, easy to confuse:

- **`summary.md`** (top level) — the **automated** git-telemetry rollup the daily
  run writes. Machine-generated and author-scoped. Never hand-write it; every run
  rewrites the file.

  It holds **one section: the latest run**, so it stays a fixed-size dashboard
  rather than growing a section a day. On a day with no new commits it keeps the
  last real work and just re-dates the heading, which then names both dates —
  `## 2026-08-10 — no new work since 2026-08-04` means "this status is current;
  the work it describes is from the 4th". For the day-by-day history, the file is
  committed on every run: `git log -p summary.md`.
- **`.workspace/project/status/`** — **hand-written** periodic status reports, the kind you
  bring to a status-review meeting. Installed by the vendored
  `create-project-system`, entirely optional, and many workspaces never use it.

`daily-plan-summary.md` is the forward-looking twin of `summary.md`: every
`.workspace/daily-plans/*/daily-plan.md` aggregated behind an "At a glance" table, with
the `_workspace` plan first and stale plans flagged.

**Neither deliverable is archived.** Both are rewritten in place, and the
day-by-day history of each is `git log -p <file>` — every run commits them, so
that history is written for free, diffable, and impossible to get out of sync.
There used to be a dated snapshot of `daily-plan-summary.md` under
`.workspace/state/archive/`; it was removed, because it was a second copy of a
history git already had, it grew without bound, and nothing read it.

## 7. The child commit kernel

Each tracked repo carries a `git-workspace-commits` block in its own `CLAUDE.md`
holding the commit schema this workspace parses:

```
<domain>(<scope>): <high-level functional summary>
- [Context]: why this was done / what was learned
- [Impact]: how it alters the project or system behavior
```

That is telemetry, not decoration — it is the only input the rollup has, so
titles are written for a reader who has never seen the repo.

The block is **committed to a shared repo**, so it names no workspace, no
developer, and no version: several developers may track the same repo from their
own workspaces, and anything personal in it would make them overwrite each
other's block forever. It is commit-discipline **only** — plans live
per-developer under `.workspace/daily-plans/`, so a tracked repo should have no
`daily-plan.md` of its own.

`inject-kernel.py` never commits inside a child repo. You `cd` there and commit,
so the change lands with your identity and that repo's hooks.

### 7.1 Repos that opt out

Every repo in the workspace folder is registered, but some must not carry the
block:

- a repo whose `CLAUDE.md` another tool generates, so an injected block would be
  overwritten or would leak into that tool's output;
- a test fixture.

For these, `repos.yml` records `inject_kernel: false`. **An absent field means
inject**, so a workspace that never opted out behaves as it always did.

| You want to | Run |
|---|---|
| register a repo with the opt-out | `add-repo.py <url> --no-kernel` |
| opt out a repo already registered | `make kernel-opt-out ARGS="<name>"` (`inject-kernel.py <name> --opt-out`) |
| clear the opt-out and inject | `make kernel-opt-in ARGS="<name>"` (`inject-kernel.py <name> --opt-in`) |

An opted-out repo is skipped by `inject-kernel.py --all`, is not reported by
`--check`, and is not injected by `add-repo`'s reconcile. Naming it explicitly
(`inject-kernel.py <name>`) prints that it opted out and writes nothing. The
README roster marks it `no kernel`.

`--opt-out` **does not remove** a block already in the child's `CLAUDE.md`.
Remove it by hand inside the child, and commit there.

The opt-out is separate from `mute-repo.py --skip`. A repo can skip the rollup,
skip the kernel, both, or neither.

## 8. The workspace task-system is a triage area

`.workspace/project/tasks/` tracks work that belongs to **no single child repo** —
inter-repo chores, infrastructure, and ideas that have no repo home yet. Work
flows *downward*:

- An idea lands as a workspace task **before** it has a repo.
- A workspace task **graduates** when it earns one: add a subtask "create repo X",
  run `add-repo.py`, then migrate the remaining work into that child repo's own
  task-system. Cross-boundary moves are manual today — recreate in the child,
  close in the workspace.
- Anything that clearly belongs to an **existing** child repo belongs in *that
  repo's* task-system, not here. This one is for the homeless work.

`.workspace/daily-plans/_workspace/daily-plan.md` is that task state rendered as a
plan, redrafted by `make replan`. It is **forward-looking only** — the
workspace's own commits are meta-noise, so unlike a child repo's plan it carries
no retrospective git summary.

Plans live in the workspace rather than in the child repos because they are
*per-developer intent*: each developer's own workspace holds their own plans, so
two developers never collide over one shared plan file.

## 9. Working across repos

The `CLAUDE.md` kernel holds the rule: announce any command or file change
outside the session's root first, tagged `[<workspace>/<repo>]`. Use the same
tag on the result and on any question you stop to ask. This section says why.

- **The status line names the session root.** It does not move when you `cd`.
  A session rooted in one repo can spend an hour committing to another, and the
  screen still names the first.
- **Prompts can cover the status line.** An interactive prompt can hide that
  line entirely. At the moment someone is choosing, the only statement of
  *where* is the one you wrote.
- **An untagged cross-repo write looks local.** The reader cannot tell it from
  a write to the session's own repo. It is also the write they most want to
  challenge.

Put the tag in the message, not only in the command. A reader skims the
message; the path inside a command is easy to miss.
