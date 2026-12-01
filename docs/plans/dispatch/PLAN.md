# PLAN — dispatch

**Let the workspace leader start a background agent on an existing task, in a
registered worktree, and watch its status and relay its questions.**

Started 2026-10-22, from a `dev-workspace` leader proposal. Task files: drafted
inline below until they stop moving. Durable design lives in `DESIGN.md`; this
file is only this effort.

Follows [`proposals`](../proposals/PLAN.md), which turns an idea into a task in
the target repo. This effort starts work on such a task. It also replaces the
part of [`mail`](../mail/PLAN.md) that left reply paths out of scope.

Provenance for the transferable lesson: the second-brain note
`[[leader-agent-across-a-multi-repo-workspace]]`
(`vault/resources/leader-agent-across-a-multi-repo-workspace.md`).

## Overview

The leader in the workspace does two separate things: hand-over (`proposals`)
and work start (this effort).

```
                               YOU
                    ideas · answers · approvals · merges
                                │
                                ▼
 ┌──────────────────── WORKSPACE (dev-workspace) ────────────────────┐
 │  LEADER session  (rooted at workspace root, auto mode)            │
 │                                                                   │
 │  proposals/   rough ─► shaped ─► ready ─► handed-over ─► closed   │
 │  runs/<id>/   status.json · questions · replies · logs            │
 └─────────┬──────────────────────────────────────┬──────────────────┘
           │ 1. HAND-OVER   (claude -p)           │ 2. WORK START  (claude -p &)
           │ "create a task from this proposal"   │ "work on task 31"
           ▼                                      ▼
 ┌─ child repo · main checkout ─┐    ┌─ child repo · registered worktree ─┐
 │ CHILD session (repo's rules) │    │ CHILD session (repo's rules)        │
 │ creates + commits task 31    │    │ builds on a branch, commits         │
 │ replies: "31"                │    │ turn script ─► status.json          │
 └──────────────────────────────┘    │ questions ◄──► leader ◄──► you      │
                                     └─────────────────────────────────────┘
         task system: owns accepted work           you review + merge
```

Since decision 27 (2026-11-30, amending 26), work start makes a branch in
its own worktree by default, as the box above shows. On-main mode, in the
child's **main checkout** like hand-over, is the opt-in, with `--main`, for
tiny edits. The leader merges a branch run only when the owner asks,
fast-forward only (decision 25; `013`).

## Where I left off

_Rewritten wholesale by `/wrap` at the end of each session — state, not a log.
Never append a new dated entry; overwrite._

**Frozen 2026-11-30** (owner, dispatch-106). `dispatch` stops at what is
built; product work comes next. `006`, `007`, `008` and `012` are deferred
until real use shows a need. Only small fixes for safety gaps found in use
are allowed. `014` is one: the owner approved it as a fix for a gap found
in use (throttle-5, 2026-11-30).

- **current task** — none. The last build, 2026-11-30 on branch
  `work/dispatch-throttled`, built `014`: a run that the usage limit stops
  is `throttled`, with its reset time (decisions 35-38, schema 6, suite
  `8z5`). `015`, an automatic resume, is filed and deferred (decision 39).
  The build before, on `work/dispatch-hardening`, closed three safety gaps
  (decisions 31-33) and the reply-format rule (decision 34).
  `002`-`005`, `010`, `011`, `013` and `014` are done.
- **next concrete step** — the leader reviews and merges
  `work/dispatch-throttled`. The push alert is still not installed on any
  machine; installing it is the owner's call. The workspace leader's rules must drop `--branch` (the
  leader's change, not this repo's; `013` done-when 8) and its interim cap
  rule, now built as `run_max_open`.
- **files mid-edit** — none.
- **uncommitted / unpushed** — none uncommitted; not pushed.
- **deferred loose ends** — `011` gap 5 (the leader's status file); `25`
  phase 1 has no measure yet; reading `keep` from `config.yml` waits on
  `dogfood` `32` open question 3.
- **open questions** — see **Open questions**; 9, 11 and 13 are answered.
  2 stays partly open (whether auto mode alone is enough); the freeze does
  not need it.

## Why

Hand-over gives the target repo a task. Starting work on it still means the user
opens a terminal in that repo and drives an agent by hand. The leader should be
able to start that agent, keep it isolated in its own worktree, and tell the
user when it stops or has a question.

| | Hand-over (`proposals`) | Work start (this effort) |
|---|---|---|
| Input | A ready proposal | An existing task ID |
| Output | A task or epic ID | A branch ready for review; with `--main`, commits on the default branch (decisions 25, 27) |
| Worktree | No — the target's main checkout | Yes by default, listed machine-locally (decisions 20, 27). With `--main`, no — the main checkout |
| Session | Short `claude -p`, rooted in the target | `claude -p` in the background, rooted in the main checkout or the worktree; each reply is `claude -p -r <id>` |
| Back-and-forth | None | Status, questions, replies |

## Dependencies

All three are **pulled into this effort** — `12` and `25` on 2026-11-12, `32` on
2026-11-17 (user). This effort drives them;
it no longer waits on `dogfood` to be un-parked. Their files stay in
`docs/plans/dogfood/` and keep their `dogfood` numbers — those paths are already
referenced from the master plan, from `dogfood`'s task table and from `26`, and
renumbering them into this effort's `001`-`008` scheme would break every link
for no gain. State is a field a plan owns, not a filesystem location.

| Task | What dispatch needs from it |
|---|---|
| [`dogfood` `12`](../dogfood/12-worktree-membership.md) | Its findings on worktree entries (remote run, routine flag, double counting), which the work-start verb must avoid. The verb itself is not `12`'s: decision 18 gives work start its own, simpler verb, and `12`'s bare-clone verb waits |
| [`dogfood` `25`](../dogfood/25-worktree-divergence-is-invisible-debt.md), phase 1 | Divergence measurement. Every work-start worktree creates drift-from-`main` debt, and `status` cannot see it today |
| [`dogfood` `32`](../dogfood/32-child-sessions-skip-parent-instructions.md) | The lister of parent instruction files that `002` passes as `claudeMdExcludes`, and the same exclusion for tabs the user opens in a child. Without it every child session loads the wrapper's rules |

None needs [`proposals`](../proposals/PLAN.md). That is why this effort can
hold the active slot ahead of it — see the master plan's "Order, and why".

`dogfood` `26` puts parallel work on the task record (a `Worktree` field). A
work-start worktree is that field made real.

## Scope

**In:**

- By default, creating a worktree for a task that the workspace can see,
  through the work-start worktree verb (decisions 18, 20 and 27).
- With `--main`: starting work in the repo's main checkout, for tiny edits
  (decisions 26, 27). At most one open on-main run per repo.
- Starting `claude -p` in the background, rooted in that folder, and
  resuming it with `claude -p -r <id>` to answer its questions (decision 13).
- A run directory on the workspace side for status, questions, replies, and logs.
- The turn script, which writes each turn's start, exit and end state
  (decision 22; it replaced the planned `Stop` hook).
- Leader verbs: start work, list runs, show status, reply.
- Merging a finished branch run, only when the owner asks, fast-forward only
  (decision 25).
- Removing the worktree after the merge, through the same verb
  (decision 18).
- Tests, and graduating the decisions into `DESIGN.md`.

**Out:**

- **Pushing, and any merge the owner did not ask for.** The leader pushes and
  merges only when the owner asks; a merge is a fast-forward or nothing
  (decision 25, amending decision 3). The leader never commits in a child
  repo, never rebases, and never resolves a conflict.
- **Changes inside child repos.** The status channel is injected at launch; no
  child repo gains a hook or a tracked file. One exception, from `dogfood` `32`:
  the repo verbs write `claudeMdExcludes` into each child's **untracked**
  `.claude/settings.local.json`. Nothing is committed in the child.
- **Rebasing a diverged worktree.** That is `25`'s `make integrate`, typed by the
  operator, never run by the leader.
- **Claude Code's built-in worktree (`-w`).** The workspace cannot see it.

## Tasks

In build order.

`009` is done (decision 14), and `001`-`004` were revised to match it on
2026-11-28. `001` is done (2026-11-28). `002`, `003`, `004`, `005`, `011`
and `013` were closed on 2026-11-30 (owner, dispatch-106), and `010` was
built and closed the same day (decision 33). `006`, `007`, `008` and `012`
are deferred: the plan is frozen (see **Where I left off**). `014` was a
fix the owner approved under the freeze, built 2026-11-30; `015` is
deferred. The three pulled-in
tasks gate `002` (`12`, `32`) and `005` (`12`, `25`). Their
canonical status lives in their own files, not here.

| # | Task | Status |
|---|---|---|
| 009 | question: do Claude Code's built-in background sessions already do part of work start? | done — decision 14 |
| 010 | need: a cap on how many child sessions the leader runs at once — decided and built 2026-11-30 (decision 33, suite `8z4`): `run_max_open`, default 2 | done |
| `dogfood` [`12`](../dogfood/12-worktree-membership.md) | the long-lived bare-clone worktree verb — not built now (decision 18); work start has its own verb, `002` step 1 | see `12` |
| `dogfood` [`25`](../dogfood/25-worktree-divergence-is-invisible-debt.md) | divergence measurement, phase 1 only | see `25` |
| `dogfood` [`32`](../dogfood/32-child-sessions-skip-parent-instructions.md) | child sessions skip the instruction files above them: the lister, and the untracked settings for user-opened tabs | see `32` |
| 001 | the run directory and its `status.json` schema — schema in `template/workspace/scripts/_runs_lib.py` | done |
| 002 | the launch: worktree, background `claude -p --session-id`, run directory, turn script — steps 1-5 built 2026-11-28 (suite `8s`-`8u`, live section `11`); worktrees moved to the machine-local list the same day (decision 20); done-when 7's resume half passed 2026-11-30 through `004`'s reply verb | done — closed 2026-11-30 (dispatch-106) |
| 003 | the end-of-turn state, set by the turn script — decision 22 dropped the `Stop` hook built 2026-11-28; rebuilt in `run-turn.py` 2026-11-29 (suite `8v`, live section `11`); implements decision 17 | done — closed 2026-11-30 (dispatch-106) |
| 004 | status, questions, and replies: `status.json` as the record, `claude agents` as the live view — built 2026-11-30 (suite `8w`, live section `11`); settles open question 12 (decision 23) | done — closed 2026-11-30 (dispatch-106) |
| 011 | need: a periodic, read-only status dashboard for the leader and its children — on `004`'s reader (decision 21): a watch view and a push alert. Watch view built 2026-11-30 (suite `8z`): `make runs ARGS=--watch`, age flags, token counts (decision 28). Push alert built 2026-11-30 (suite `8z3`): `runs-alert.py`, `make runs-alert-install` / `-remove`, `launchd` + `osascript` (decision 29); not installed on any machine | done — closed 2026-11-30 (dispatch-106) |
| 005 | end of run: branch for review, worktree removal after merge — built 2026-11-30 under decision 24 (suite `8x`, live section `11`): `make run-end`, `make run-stop`, `make runs-clean`, ended runs hidden from `make runs`; `25`'s divergence measure left as a note. Merging moved to `013` (decision 25) | done — closed 2026-11-30 (dispatch-106) |
| 013 | on-main mode, and the merge on request — built 2026-11-30 under decisions 25 and 26 (suite `8y`, live section `11`); default swapped the same day under decision 27: branch mode by default, `start-work --main` opts in to on-main; `make run-merge`, fast-forward only; schema 4. `--branch` alias removed and merge-6 confirmed 2026-11-30. A turn starts without the leader's `make` variables (decision 30, suite `8z2`), and `start-work` names `make run-end` as the closing step, 2026-11-30 | done — closed 2026-11-30 (dispatch-106) |
| 014 | gap: a run that the Claude usage limit stops reads as a question — built 2026-11-30 under decisions 35-38 (suite `8z5`): `throttled` state, `throttled_until`, schema 6 | done |
| 015 | auto-resume a throttled child after its reset — filed 2026-11-30, no code (decision 39) | deferred |
| 006 | the leader skill gains work start | todo |
| 007 | acceptance tests | todo |
| 012 | need: a lean `CLAUDE.md` in every workspace once `dispatch` and the `proposals` leader skill ship — the interim leader rules leave it | todo |
| 008 | graduate the durable decisions into `DESIGN.md` | todo |

### 009 — question: does `claude --bg` already do part of work start?

Filed 2026-11-27 from the workspace leader's triage task `db4c27`. **Settle
this before more of `dispatch` is built.** This task records the question; it
does not answer it.

**The question.** Claude Code's built-in background sessions start a session,
list it, show its status, and let the user join it. Work start plans to build
the same things (`001`-`004`). How much of that does `dispatch` still need to
build, and how much can it take from Claude Code?

**Facts found 2026-11-26** (leader, while the user asked how to see what each
session is doing; Claude Code version not recorded, 2.1.332 installed on
2026-11-27):

- `claude agents --json` lists every active session, interactive and
  `claude -p`. Each entry has `pid`, `cwd`, `kind`, `name`, `status`
  (`idle`/`busy`) and `sessionId`. `--all` adds finished background sessions.
  `--cwd <path>` filters.
- `claude --bg` starts a session in the background and prints an ID.
  `claude attach <id|name>` opens it in a terminal. `claude logs` prints its
  recent output. `claude stop`, `rm` and `respawn` manage it.
- `-n <name>` names any session. Leader rule 2 now starts children with
  `-n child:<repo>:<task>`.
- Subagents (the Agent tool) run inside their parent session. Neither
  `claude agents` nor `ps` shows them. Their label is the Agent tool's
  `description`, shown in the parent session's UI.

**What `--bg` could give the leader.** The user can attach to a child and watch
or answer it directly. The leader then does not relay every question.

**What this plan already says.** Read these before testing:

- Decision 13 rejected `--bg` for work start, because `--bg` refuses a folder
  whose trust prompt was never accepted, and every work-start worktree is new
  (open question 8). Any move back to `--bg` must answer that cost again.
- Open question 7 found that `--bg` with `--settings` applies
  `claudeMdExcludes` (2.1.327).
- **Conflict.** The CLI facts table and open question 9 say `claude agents`
  does not see a `-p` run. The 2026-11-26 finding says it lists `claude -p`
  sessions. If the finding holds, it may answer question 9 even with no `--bg`.

**What to test**, on the installed version:

1. Does `claude --bg` accept `--settings` with `claudeMdExcludes`, and
   `--permission-mode auto`, together? Use the marker-phrase test from
   `dogfood` `32`.
2. Does `claude --bg` still refuse an untrusted folder, such as a new worktree?
   This is the cost behind decision 13.
3. How does a leader read a `--bg` session's final reply? Today the leader reads
   the result of `claude -p --output-format json`. Candidates: `claude logs`,
   the transcript under `~/.claude/projects/`, or something else.
4. Is `claude agents --json` enough for status? Check that it lists a
   background `claude -p` run. Check whether `idle`/`busy` can tell "waiting on
   a question" from "finished" (open question 5).
5. What does `dispatch` still add on top? At least: the registered worktree
   (decisions 2 and 8), the task ID wired into the run, and the report block
   the leader reads back. List anything else found.

**Results** (2.1.332, 2026-11-28, run by child session
`child:create-git-workspace:dispatch-009`). Tests 1 and 4 ran `--bg` in this
repo's folder, which was already trusted. The `-p` runs and test 2 used a
throwaway `/tmp` fixture: a parent `CLAUDE.md` with one marker phrase and a
child `CLAUDE.md` with another. All test sessions were stopped and removed.

1. **Pass.** `--bg` takes `--settings` with `claudeMdExcludes` and
   `--permission-mode auto` together. The excluded `dev-workspace/CLAUDE.md`
   did not load. The control parent `cornjacket/CLAUDE.md` and the repo's own
   file loaded. The transcript records `"permissionMode":"auto"`.
   `claude --bg -n d009:t1 --settings '{"claudeMdExcludes":["<dev-workspace>/CLAUDE.md"]}' --permission-mode auto "<list CLAUDE.md headings, no tools>"`
2. **Still refuses.** In a new `/tmp` folder: "Workspace not trusted. Run
   `claude` in <path> once and accept the trust prompt, then retry." (exit 1).
   The trust prompt was not accepted. A real worktree was not tried (out of
   bounds for this test). The cost behind decision 13 stands.
   `cd <new tmp dir> && claude --bg -n d009:t1 --settings <file> --permission-mode auto "<prompt>"`
3. **The transcript.** `claude logs <id>` prints raw terminal output (escape
   codes and spinner frames), so a script cannot use it. The reply is in
   `~/.claude/projects/<encoded-cwd>/<sessionId>.jsonl`: the last `assistant`
   entry's `text` content. `claude agents --json` gives the full `sessionId`.
   No CLI command returns the reply as clean text.
4. **Background sessions: yes. `-p` runs: only while running.**
   - A `--bg` entry has `kind: background`, an `id` and a `state` field.
     `state` is `working`, then `done` after a normal end. A pending
     `AskUserQuestion` shows `status: waiting`, `state: blocked`. A question
     asked in plain text at the end of a turn shows `status: idle`,
     `state: blocked`. So `state` tells "waiting on a question" from "finished",
     and `status` alone does not.
   - A background `claude -p -n d009:p` run is listed while it runs, as
     `kind: interactive`, `status: busy`, with no `id` and no `state`. Once the
     process exits it is gone, even with `--all`. This settles the conflict:
     the 2026-11-26 finding holds for a running `-p`, and the CLI facts table
     holds after exit.
   - Polled with `claude agents --json --all`, filtered on `name`.
5. **What `dispatch` still adds.** The three listed items, plus:
   - Per-folder trust for any new worktree, if `--bg` is used (test 2).
   - A clean way to read the final reply. With `-p` it is the
     `--output-format json` `result`. With `--bg` it means parsing the
     transcript (test 3).
   - Status after a `-p` run exits. `claude agents` forgets it, so the exit
     code and the JSON result must be kept, for example in the run directory.
   - The run's `--settings` file on every resume (decision 12; unchanged).

**Also found** (asked by open questions 10 and 11, cheap to check in the same
fixture):

- `claude -p --session-id <uuid> --output-format json` uses the chosen ID. The
  JSON `session_id` and the `claude agents` entry both show it.
- A `Stop` hook from `--settings` fires under `-p` and again under `-p -r`
  (one line per run in the hook's log file).
- A background `-p` with no stdin waits 3 s and warns. Launch it with
  `< /dev/null`.

**Decided 2026-11-28 by the owner: combine** — see decision 14. The
recommendation below was accepted as written.

**Recommendation.** Combine: keep decision 13
for the launch, and add `claude agents` as a live view.

- Keep `-p` to start and `-p -r` to reply. `--bg` still needs trust in every
  new worktree (test 2), and no option to remove that is any better than in
  open question 8.
- `-p` gives what `--bg` does not: a chosen session ID, a clean JSON result,
  and a `Stop` hook that fires on each turn.
- Use `claude agents --json` (filtered on the `-n child:<repo>:<task>` name)
  only to show "running now" and the PID. It cannot be the record, because the
  entry disappears on exit.
- The cost of decision 13 stays: no `attach`, and no `state` field under
  `-p`. "Waiting" against "done" must still come from the run's own result
  (open question 5).
- Revisit `--bg` if Claude Code adds a way to trust a folder from the CLI.

**Proposed updates to open questions** (applied 2026-11-28 with decision 14):

- **5:** Partly answered. Under `--bg`, `state` (`blocked` / `done`) answers it.
  Under `-p` there is no `state`, and the process exits either way, so the
  question stays open for decision 13.
- **9:** Answered in part. `claude agents --json` lists a running `-p` run by
  name, with PID and session ID. After exit, the leader needs the exit code and
  the `--output-format json` result.
- **10:** The `Stop` hook fires under `-p` and `-p -r`. Process exit also marks
  the end of each turn, so `003` may shrink. The hook-merge question stays.
- **11:** Answered. `-p --session-id <uuid>` works, and `--output-format json`
  reports the same `session_id`.

**Done when.** The user has a recorded decision: keep decision 13, replace it,
or combine the two (for example `-p` to start, `claude agents` for status). The
answer is written into **Decisions**, and open questions 5, 9, 10 and 11 are
updated where it answers them. `001`-`004` are revised to match, as a separate
step (done 2026-11-28).

**Out:** no code in this task.

### 010 — need: a cap on concurrent child sessions

Filed 2026-11-27 from the workspace leader's triage task `9cebdd`. This task
records a need. It does not design or build anything. It sits after `009`
because the owner asked for that. Its place in the build order is not decided.

**Owner decision (2026-11-27).** Hand this to `dispatch`. Until `dispatch`
ships a cap, the workspace leader follows an interim rule.

**Interim rule (the starting point the design replaces).** The leader runs at
most **2 child sessions at once, across all repos**.

**Why tokens matter.**

- The user is on the $20 plan (master [`PLAN.md`](../../../PLAN.md), `cadence`
  row).
- All sessions share one usage limit. N agents use the 5-hour window N times
  faster. They do not add capacity.
- When the limit is reached, every session stops, including the leader. Then
  nobody is left to report status.

**Why review capacity matters more.**

- Each active agent makes diffs, questions, and branches that the user must
  handle. `dispatch` routes all of them through the user.
- Past 2–3 agents, work waits on review, not on tokens.

**Proposed direction (not decided).**

1. A fixed cap in workspace config (for example `max_active_runs`). Default 1–2
   on the $20 plan. At the cap, the leader queues the run and says why.
2. Measure the token cost of each dispatch run before tuning the cap. `cadence`
   task [`30`](../cadence/30-per-run-token-cost.md) already does this for
   rollup runs. Reuse that approach.
3. Size the cap so the leader keeps enough budget to report and relay
   questions.
4. Defer automatic throttling from remaining quota. The quota is hard to read
   reliably.
5. Count runtime conflicts separately. Two worktrees that need the same local
   service conflict even with tokens to spare (second-brain note
   `git-worktrees-for-parallel-ai-work`).

**Related:**

- [`proposals` `009`](../proposals/PLAN.md) — the cross-repo priority order.
  The cap decides how many repos from that order run at once.
- `00e897-agent-status-dashboard` (still in the workspace triage) — supplies
  the per-run token count.

**Done when.** The user has a recorded decision on the cap: where it lives, its
default, and what the leader does at the cap. The decision is written into
**Decisions**, and the build work is filed as its own task or folded into
`001`-`006`.

**Out:** no code and no design decisions in this task.

**Decided and built (owner, 2026-11-30; dispatch-105):** decision 33. The
cap is `run_max_open` in `config.yml`, default 2. It counts every run that
is not ended, across all repos. At the cap, `start-work` refuses and names
`make run-end`; there is no queue. The build was folded into `start-work`
(suite `8z4`). Done.

### 011 — need: a periodic agent status dashboard

Filed 2026-11-27 from the workspace leader's triage task `00e897`. This task
records a need and what already exists. It does not design or build anything.
**Depends on `009`**: its answer can change what the dashboard reads. It is
built right after `004`, on `004`'s reader (decision 21).

**Owner decision (2026-11-27).** Hand this to `dispatch`. No interim work.

**The user's requirements (2026-11-12).**

- One line per agent, the leader and each child: state, a short description of
  the task, and the token count when the run is finished or stale.
- Refresh on a fixed interval in the terminal.
- "The dashboard is not intelligent." Only agents spend tokens, and only to
  write their own status.
- The first list of states (`dispatched`, `in-progress`, `completed`, `stale`)
  is replaced by gap 1 below.

**Added by the owner (2026-11-28, decision 21).** One reader, two outputs:

- **(a) Watch view.** `make runs --watch` (or `make dashboard`) redraws the
  table every N seconds in a terminal. This is the requirement above.
- **(b) Push alert.** A macOS `launchd` job runs the same reader every few
  minutes. It posts a desktop notification only when:
  - a run's state changes to `waiting`, `finished` or `stopped`, or
  - a `running` or `waiting` run passes the age limit (gap 2).

  When no run is active, it does nothing. It keeps a small machine-local
  "last seen" file under `/.workspace/runs/` to detect a change.
- Neither output uses Claude or spends tokens. A script reads `status.json`.
  A Claude `/loop` or a scheduled agent is ruled out for both.

**Overlap with this plan (check before designing).** This plan already has the
inputs:

- `001` — the run directory `.workspace/runs/<date>-<slug>/` and its
  `status.json` (target repo, task ID, worktree, branch, session ID, state,
  last update).
- `003` — the end-of-turn state the turn script writes into `status.json`
  (decision 22).
- `004` — the leader verbs `make runs` and `make run-status`. These run on
  demand, not on an interval.

The dashboard is the periodic, read-only view of those files. It must not make
a second status format.

**Gaps against this plan as written.**

1. **State names — decided (user, 2026-11-12).** Use this plan's vocabulary:
   `running`, `stopped`, `waiting`, `finished`. No new names. The dashboard
   shows what `status.json` says.
2. **Age, not extra states.** The dashboard shows an age column (time since the
   last update) and colors rows by age:
   - `finished`: recent finished work stands out; old finished work is dimmed.
     This separates new results from old ones without a new state.
   - `running` / `waiting`: an age past a threshold is flagged (for example
     red). This replaces a `stale` state. A dead or hung agent writes nothing,
     so only the dashboard can detect it, from the age alone. That stays
     deterministic.
   - The thresholds are config values. Color is an aid only: the age column
     carries the same information for plain-text or no-color output.
3. **No task description in `status.json`.** Write it once at launch, from the
   task title, not on each update.
4. **No token count.** A script can read the session transcript and sum the
   usage fields. That costs no tokens. Check the transcript format against the
   installed version first. *Decision 22 removed the `Stop` hook first named
   here; the turn script knows the transcript path from the session ID.*
5. **The leader has no status file.** The leader needs one too, written the
   same way.

**What exists since 2026-11-26** (added by the leader):

- `claude agents --json`, built into Claude Code, lists every active session,
  interactive and `claude -p`, with `pid`, `cwd`, `kind`, `name`, `status`
  (`busy`/`idle`), `sessionId` and `startedAt`. It costs no tokens. `009` asks
  whether it replaces part of `status.json`.
- The leader starts children with `-n child:<repo>:<task>`, so the session name
  carries the purpose.
- `dotfiles` has `claude-sessions` and `claude-children [workspace]`. They print
  that list as a table. A refresh loop works today:
  `while clear; claude-children dev-workspace; do sleep 10; done`.
- **Still missing:** per-run token counts, an age threshold that flags a stuck
  `busy` session, and a task description beyond the session name.

**Shape — decided (decision 21).** Both outputs run `004`'s reader, the one
behind `make runs`, so the views can never disagree. Not decided: the verb
name, `make runs --watch` or `make dashboard`. *Part 1 built
`make runs ARGS=--watch`, with its reasons below. Decision 28 (owner,
2026-11-30) records it.*

**Related:**

- `010` — the cap on concurrent child sessions. It uses the token counts.
  (The triage filed it as `9cebdd`.)
- `cadence` task [`30`](../cadence/30-per-run-token-cost.md) — per-run token
  cost for rollups. Reuse its counting method.

**Done when.** The user has recorded decisions on the open parts: the reader
and verb, the age thresholds and where they live, the token-count method, the
leader's status file, and for the push alert: how the `launchd` job is
installed and removed, its interval, and the notification tool. They are written into **Decisions**. The build work
is filed as its own tasks or folded into `001`-`004`, building only what `009`
shows Claude Code does not already give.

**Out:** no code and no design decisions in this task. *Superseded for the
watch view by the owner's brief of 2026-11-30, which asked to build it
(part 1 below). The push alert stays proposal-only.*

**Built 2026-11-30, part 1: the watch view** (suite section `8z`). Built
under the owner's brief. The owner recorded the verb, the defaults and the
token method as decision 28 (2026-11-30).

- **Verb: `make runs ARGS=--watch`** (`runs.py list --watch`), not a
  `make dashboard` alias. Why:
  - One verb, one reader: the watch is `make runs` redrawn, and `--all` and
    `--no-live` work the same in both.
  - No second `make` target to keep in step with the first.
  - Decision 21 names `make runs --watch` first.
- **The reader:** every frame calls `_runs_reader.read_runs()`, the call
  behind `make runs`. No second status format, and no Claude call. The
  reader is unchanged.
- **One line per open run:** repo, task, title, state, mode (`main` or
  `branch`), turn, age, tokens, flag. A header line names the interval, the
  time, and both limits. Ended runs are hidden with a count, as in
  `make runs`.
- **Redraw:** on a terminal, each frame clears the screen. Off a terminal,
  frames are printed one after another, so a pipe or a log keeps them.
  `--interval N` overrides the interval for one call. `--count N` stops
  after N frames (for scripts and tests). `--json` is refused with
  `--watch`.
- **Ctrl-C:** SIGINT or SIGTERM stops the loop. It prints `watch stopped`
  and exits 0, with no traceback. The script sets its own SIGINT handler,
  because a shell starts a background job with SIGINT ignored. Under
  `make`, `make` itself ends on the same SIGINT, as for any target; it
  prints no error line.
- **Age flags (gap 2).** The FLAG column says it in words, and color repeats
  it:

  | Run | FLAG | Color |
  |---|---|---|
  | `running` or `waiting`, older than the age limit | `over <N>m` | red |
  | `running`, no live process (the reader's mismatch) | `MISMATCH` | red |
  | `finished`, younger than the recent window | `new` | bold |
  | `finished`, older | none | dimmed |
  | ended (`--all`) | none | dimmed |

  `stopped` gets no flag: gap 2 names none. Color is off when `NO_COLOR` is
  set to any non-empty value, or when the output is not a terminal.
- **Config keys,** in `.workspace/config.yml`, defaults in
  `_runs_lib.WATCH_CONFIG`. The template carries them as comments, like
  `run_retention_days`. A bad value (not a whole number, or under the
  minimum) stops the view with a message naming the key.

  | Key | Default | Minimum |
  |---|---|---|
  | `run_watch_interval_seconds` | 10, the interval of the `claude-children` loop in `dotfiles` | 1 |
  | `run_age_limit_minutes` | 60 | 1 |
  | `run_recent_minutes` | 120 | 0 |

- **Token count (gap 4): built**, in `_runs_tokens.py`, for `waiting`,
  `finished` and `stopped` runs only. A `running` run shows `-`: its
  transcript is still being written.
  - **Where:** `<config>/projects/*/<session_id>.jsonl` and
    `<config>/projects/*/<session_id>/subagents/*.jsonl`, where `<config>`
    is `$CLAUDE_CONFIG_DIR`, else `~/.claude`. It finds the session ID in
    any project folder rather than encode the run's folder path: a
    symlinked path (`/tmp`, `/private/tmp`) encodes differently from the
    path on record.
  - **The format** (2.1.332, checked on six real transcripts on
    2026-11-30): an API response is an `assistant` record with
    `message.id` and `message.usage`. Claude Code writes one record per
    content block, and each repeats the same `id` and `usage`. In every
    file checked, the repeats were identical. So the sum counts each
    `message.id` once; a plain sum counts a response two or three times.
  - **The count:** `in` = input + cache creation + cache read; `out` =
    output. This is the split `cadence` `30` names. Cache reads are most of
    `in`: this build's own session read `4.6M/34k`.
  - **Safe:** read-only. A non-JSON line (a half-written last line) is
    skipped. An unreadable file gives `-` for the run, never a partial
    count. Results are cached by file size and mtime, so a redraw re-reads
    only a changed file.
  - **Risk:** the transcript is an internal file, not a documented
    interface. A format change shows as wrong counts, not a crash.
    `cadence` `30`'s method, the `usage` in `--output-format json`, is
    documented; the run folder already keeps it per turn in
    `turns/<n>.json`. It was not used here: it misses a killed turn, and
    the brief named the transcript.

| Brief item | Result |
|---|---|
| one redraw against fixture runs, color off, then stop | pass (`8z`): one frame, every column, no escape code with `NO_COLOR` on a pipe |
| age flags | pass: `over 60m`, `MISMATCH`, `new`, none for old `finished` and for `stopped`; red, bold and dim on a terminal, plain without |
| config defaults, config values, a bad value, `--interval` | pass |
| token count | pass: duplicate records counted once, subagents included, a half-written line skipped, no count for a `running` run |
| Ctrl-C | pass: SIGINT to the process group after two or more frames gives exit 0, `watch stopped`, no traceback |
| no `status.json` rewritten, wrapper clean | pass |

**Push alert: proposals, accepted as decision 29.** The owner
accepted all four on 2026-11-30 (dashboard-16). *Built the same day:
part 2 below.*

1. **Install and remove — proposal:** two `make` verbs,
   `make runs-alert-install` and `make runs-alert-remove`.
   - Install writes `~/Library/LaunchAgents/<label>.plist` and runs
     `launchctl bootstrap gui/<uid> <plist>`. The label carries the
     workspace name (`com.git-workspace.<name>.runs-alert`), so two
     workspaces on one machine do not collide.
   - Remove runs `launchctl bootout gui/<uid>/<label>` and deletes the
     plist. A second install or remove does nothing and exits 0.
   - The job runs `python3 .workspace/scripts/runs-alert.py`, with
     `make runs-alert` to run it once by hand.
   - No tracked wrapper file changes: the plist is per machine, like
     `.workspace/runs/`. The guide's `pull.sh` `launchd` recipe is manual;
     a verb is proposed here because the label and paths must match the
     workspace exactly, and removal must be as easy as install.
2. **Interval — proposal:** `StartInterval` 180 seconds (3 minutes), from
   a config key `run_alert_interval_seconds`. Install reads it; a change
   needs a reinstall. `launchd` does not run a job while the machine
   sleeps and runs it once on wake.
3. **Notification tool — proposal:** `osascript -e 'display notification
   …'`, the tool `pull.sh`'s `notify()` already uses. It is built into
   macOS and needs no install. Each alert also goes to a log,
   `.workspace/runs/.alert.log` (the plist's `StandardErrorPath`), so a
   missed banner is not lost. Known limits: macOS shows the banner as from
   Script Editor, and a click does nothing. `terminal-notifier`
   (Homebrew) fixes both but adds a dependency; not proposed as the
   default.
4. **"Last seen" file — proposal:** `.workspace/runs/.alert-seen.json`,
   machine-local and written atomically. The leading dot keeps it out of
   the reader's run list.
   - It holds, per open run: `state`, `turn`, and whether the over-limit
     alert has fired for that turn.
   - An alert fires when a run's (`state`, `turn`) changes and the new
     state is `waiting`, `finished` or `stopped`. Keying on the turn too
     means a second `waiting` after a reply alerts again.
   - The over-limit alert fires once per run and turn.
   - The first run, with no file, records the current states and alerts
     for nothing, so an install does not replay old results.
   - An ended run drops out of the file. With no open run, the job reads
     nothing else and posts nothing.
   - It reads with `live=False`: the age and the states come from the
     records, and the reader's PID check still finds a mismatch. That
     keeps `claude agents` off a 3-minute timer.

**Built 2026-11-30, part 2: the push alert** (suite section `8z3`).
Built under the owner's brief, as decision 29 settles it. Not installed on
any machine: the leader asks the owner first.

- **The check:** `runs-alert.py check` (`make runs-alert`). It calls
  `_runs_reader.read_runs(live=False)`, the reader behind `make runs`, and
  compares the open runs with `.workspace/runs/.alert-seen.json`. One
  notification per change, through `osascript`. No Claude call.
- **The "last seen" entry,** per open run: `state`, `turn`, `mismatch`,
  `over` (past the age limit). Written atomically (`_runs_lib.write_atomic`).
- **When it notifies:**

  | Change | Notification title |
  |---|---|
  | (`state`, `turn`) changes, or a new run appears, and the state is `waiting`, `finished` or `stopped` | `<workspace>: <repo> <state>` |
  | `mismatch` turns true for this state and turn | `<workspace>: <repo> MISMATCH` |
  | `over` turns true for this state and turn: `running` or `waiting`, older than `run_age_limit_minutes` | `<workspace>: <repo> <state>, over <N>m` |

  The message is `<task title> (task <task>, turn <n>)`. "Over" is
  computed on each check, so a run that drops under the limit and crosses
  it again notifies again: once per crossing. A `MISMATCH` run gets the
  MISMATCH notification only, not an age one too. A `starting` run is
  never over.
- **First check, no runs, errors:**
  - With no "last seen" file (or an unreadable one), the check records the
    open runs and notifies nothing.
  - With no open run, it posts nothing and reads nothing else. It writes an
    empty "last seen" file only when the file is missing or still lists
    runs. Without that, a missing file would make the first new run's check
    a silent first check, and its `waiting` would be lost.
  - An ended run drops out of the file and notifies nothing.
  - Every notification goes to `.workspace/runs/.alert.log`, marked
    `[not shown: …]` if `osascript` failed. An error (a bad config value,
    an unreadable runs folder) is logged with the last lines of the
    traceback; the check prints one line and exits 1. The plist has no
    `KeepAlive`, so `launchd` runs it again at the next interval, not in a
    loop. The log keeps its newer half past 512 KB.
  - Two checks at once: the second finds `.alert.lock` held and exits 0.
- **Install:** `runs-alert.py install` (`make runs-alert-install`).
  - Label `com.git-workspace.<name>.runs-alert`, `<name>` from
    `config.yml` (refused if it holds a character outside
    `[A-Za-z0-9._-]`). The plist goes to
    `~/Library/LaunchAgents/<label>.plist`.
  - The plist: `ProgramArguments` = the absolute path of the Python that
    ran the install, the absolute script path, `check`;
    `WorkingDirectory` = the workspace; `StartInterval` =
    `run_alert_interval_seconds`; `RunAtLoad` true; stdout and stderr to
    `.alert.log`; `PATH` = that Python's folder plus the system folders.
    The Python is pinned because the job needs PyYAML for `config.yml`, and
    `launchd`'s own `PATH` finds only the system `python3`.
  - Same plist and the job loaded: prints "already installed, unchanged"
    and exits 0. A changed plist (a new interval, a moved workspace or
    Python): `bootout`, rewrite, `bootstrap`, "updated".
  - A fresh load first runs a record-only check, so the job's first run
    does not replay what happened while no job was loaded.
- **Remove:** `runs-alert.py remove` (`make runs-alert-remove`).
  `launchctl bootout gui/<uid>/<label>` if loaded, then deletes this
  label's plist only. Neither present: "nothing to remove", exit 0. It
  keeps the "last seen" file and the log.
- **`bootstrap` / `bootout`, not `load` / `unload`.** Checked on macOS
  26.0.1 (2026-11-30): `launchctl help` lists both, and marks `load` and
  `unload` as legacy ("Recommended alternatives: bootstrap | enable").
  Whether the job is loaded is read with `launchctl print
  gui/<uid>/<label>`. Not checked live: the brief keeps the real
  `launchd` out of this build.
- **Config:** `run_alert_interval_seconds`, default 180, minimum 10, in
  `_runs_lib.ALERT_CONFIG`; the template's `config.yml` carries it as a
  comment. `watch_settings` now takes the table as an argument.

| Brief item | Result |
|---|---|
| first check silent; each state change once; a second `waiting` after a reply alerts | pass (`8z3`, `osascript` stub on `PATH`) |
| age limit crossed: one alert over two checks, again after a second crossing | pass |
| MISMATCH: one alert, no age alert with it; a run first seen `finished` alerts | pass |
| ended runs notify nothing and leave the file; no open run: exit 0, nothing posted, file not rewritten | pass |
| atomic write (no `.tmp` left), no `status.json` rewritten, wrapper clean | pass |
| `osascript` failure logged, exit 0; bad config logged, exit 1, no traceback on the terminal | pass |
| plist in a temp `HOME`: label, interval 180, `RunAtLoad`, absolute Python, script and workspace paths | pass (`launchctl` stub on `PATH`) |
| install twice: one plist, one `bootstrap`; an interval change reloads with the new interval; under 10 s refused | pass |
| remove deletes only its own plist, after `bootout`; a second remove does nothing | pass |
| a real `launchd` job or a real notification | not run, by the brief. No live check added |

**Done when, as of 2026-11-30.** The watch view is built, and its
choices are decision 28. The push alert is built under decision 29, not
installed on any machine. Still open: the leader's status file (gap 5).

_`001`-`004` were revised on 2026-11-28 to match decision 14 and the `009`
results. They replace the interim leader procedure
(`dev-workspace/.workspace/leader/procedure.md`, "Start a child" and "Resume a
child")._

**How the four fit together under decision 14:**

- One **turn** is one `claude -p` process: the launch is turn 1, each reply is
  the next turn (`claude -p -r`).
- One **turn script** runs every turn. It writes `status.json` before the
  process starts and again after it exits. The exit record is the part that
  `claude agents` cannot keep (`009` test 4).
- `claude agents --json` is a **live view only** (decision 14). `004` reads it
  to show "running now" and the PID. No field of `status.json` comes only from
  it.

| | Today (interim procedure) | After `001`-`004` |
|---|---|---|
| Rooted in | the child's main checkout | a registered worktree (`12`'s verb) |
| Excludes | two hardcoded paths, inline JSON | `32`'s lister, at launch, into the run's settings file (decision 12) |
| Session ID | read back from the JSON result | chosen by the leader, `--session-id` (decision 15) |
| Output | read once by the leader, not kept | kept per turn in the run directory |
| State after exit | none — `claude agents` drops the run | `status.json`: exit code, result file, state |
| Reply | `claude -p -r` typed by the leader | the same turn script, the same settings file |

### 001 — the run directory and its `status.json` schema

One directory per run, at `.workspace/runs/<YYYY-MM-DD>-<repo>-<task>/`. The
name follows the brief files (`.workspace/leader/briefs/`). The directory is
**machine-local**: untracked, never committed, never touched by `setup.sh` or
`update.sh`. It is like `.workspace/state/routine-check.json`, not like the
committed **runtime** class in `DESIGN.md` §7.3. `008` adds the row to §7.3.

The template `.gitignore` un-ignores `.workspace/`, so `001` must re-ignore
`/.workspace/runs/` after the `!` lines.

Contents:

| File | Written by | Holds |
|---|---|---|
| `status.json` | launch (`002`), then the turn script only (`002`, `003`; decision 22) | the record — schema below |
| `settings.json` | launch (`002`) | the `--settings` file: `claudeMdExcludes`, and `permissions.deny` against a push or a PR merge (decision 31); no hooks (decision 22). Every turn passes it (decision 12) |
| `turns/<n>.prompt.md` | launch, reply (`004`) | the prompt for turn `n`: the brief for turn 1, a reply after that |
| `turns/<n>.json` | turn script | stdout of `claude -p --output-format json` for turn `n` |
| `turns/<n>.stderr` | turn script | stderr of turn `n` |

Beside the run directories, `.workspace/runs/worktrees.json` lists the open
work-start worktrees (decision 20; `002` step 1). It is not part of any one
run.

`status.json` fields. **The schema's one home is the code:**
[`template/workspace/scripts/_runs_lib.py`](../../../template/workspace/scripts/_runs_lib.py)
(`FIELDS`, `STATES`, `SCHEMA_VERSION`), with the atomic `write_status` and the
validating `read_status`. `002`-`004` import it and do not restate a field.
This table describes it; if the two differ, the code wins and the table is
fixed.


| Field | Set | Meaning |
|---|---|---|
| `schema` | at launch | schema version, `6` since decision 36. Version 2 (`hook_turn`, `hook_at`) was withdrawn by decision 22 before any workspace ran it, and is not reused. A version 1 record reads as version 6 with `ended_at: null` and `mode: branch`; a version 3 record reads as version 6 with `mode: branch`; versions 1, 3 and 4 read with `turn_pid: null`; versions 1, 3, 4 and 5 read with `throttled_until: null` |
| `repo`, `task` | at launch | target repo name in `repos.yml`, task ID in its task system |
| `title` | at launch | the task title, once (`011` gap 3) |
| `worktree`, `branch` | at launch | absolute path of the folder the child runs in, and its branch: the worktree and `work/<task>`, or, on-main, the main checkout and its default branch (`013`) |
| `session_id` | at launch, before turn 1 | the UUID passed to `--session-id` (decision 15) |
| `name` | at launch | `child:<repo>:<task>`, the `-n` value and the `claude agents` filter |
| `state` | every write | `running`, `waiting`, `finished`, `stopped` (`011` gap 1), or `throttled` (decision 36) |
| `turn` | every turn | number of the current or last turn |
| `pid` | turn start; `null` at exit | PID of the live `claude -p` process |
| `exit_code` | turn exit | exit code of the last turn; `null` while it runs |
| `result_file` | turn exit | `turns/<n>.json` of the last turn |
| `started_at`, `updated_at` | at launch; every write | ISO 8601 times |
| `ended_at` | run end (`005`) | ISO 8601 time the run ended; `null` while it is open (decision 24) |
| `mode` | at launch | `branch` (the default, decision 27) or `main` (`--main`; decision 26; `013`) |
| `turn_pid` | turn start; `null` at exit | PID of the live turn's turn script, `run-turn.py`; `make run-stop ARGS=--kill` stops it and `pid` (decision 32) |
| `throttled_until` | turn exit | the usage limit's reset time, ISO 8601 UTC, when the state is `throttled`; `null` otherwise, and `null` for a throttled run whose message gave no reset time (decisions 36, 37) |

States:

- `running` — a turn process is live.
- `stopped` — the last turn exited non-zero, or left no JSON result
  (decision 16).
- `waiting` and `finished` — the last turn exited cleanly. Decision 17 gives
  the rule that picks one. `001` only reserves the names. `003` implements the
  rule (`_runs_lib.exit_state`).
- `throttled` — the Claude usage limit ended the last turn, whatever its exit
  code (decisions 35, 36; `014`).

Every write is atomic (write a temporary file, then rename), so a reader never
sees a half-written file.

**Done when:**

1. In a fixture workspace made by `setup.sh`, `git check-ignore -q
   .workspace/runs/x/status.json` succeeds and `guard.sh` passes.
2. `update.sh` over a workspace that has a run directory leaves every file in
   it unchanged, and the wrapper diff is zero lines.
3. A test creates a run directory and writes a `status.json` for an exited turn
   with `claude` absent from `PATH`. Reading it back gives every field above.
   This proves the record does not depend on `claude agents`.
4. The schema is written in one place, and `002`-`004` cite it.

Not gated by any open question. How long a run directory lives (open
question 6) is answered by decision 24 and built in `005`.

### 002 — the launch

Given a target repo and a task ID, the leader:

1. Creates a worktree on a new branch through the work-start worktree verb,
   and lists it in the machine-local worktree list (decisions 2, 8, 18
   and 20).

   **Built 2026-11-28** (suite section `8t`; moved to the local list the same
   day, decision 20):
   - Create: `add-worktree.py <repo> <branch> [--base REF] [--run ID]`
     (`make add-worktree`). It runs `git worktree add -b` from a registered
     `type: standard` repo and adds an entry with `parent_repo_path` to the
     local list. It refuses an existing branch: one branch per run. It
     changes no tracked wrapper file.
   - Remove: `remove-worktree.py <name>` (`make remove-worktree`). It runs
     `git worktree remove` from the parent, then drops the local entry. It
     refuses a dirty worktree and keeps the branch. It handles only listed
     worktrees; a `type: worktree` entry in `repos.yml` goes through
     `delete-repo`.
   - **The local list** is `.workspace/runs/worktrees.json`, under the
     ignored run folder. Its schema and its locked read-change-write are in
     [`_runs_lib.py`](../../../template/workspace/scripts/_runs_lib.py)
     (`WORKTREE_FIELDS`, `read_worktrees`, `add_worktree`,
     `remove_worktree`). Each entry holds `name`, `path`, `branch`,
     `parent_repo_path` and `run` (the run ID, or `null`).
   - **Why not the runs' `status.json` files.** The brief asked to use them
     as the list if they were enough. They are not, for three reasons:
     - `make add-worktree` can make a worktree with no run, so there is no
       `status.json`.
     - A run's record outlives its worktree (decision 24). `ended_at`
       (`005`) says the run ended, but a worktree can also go without a run
       ending.
     - The worktree exists before the launch writes `status.json`, so a
       failure between the two would hide it.

     The list does not copy a run's fields. Its `run` field points to the
     run's `status.json` for the rest.
   - Naming: the entry name and path are `<repo>-<branch>`, `/` made `-`, on
     the workspace floor, beside the parent. The launch passes the branch
     `work/<task>` (decision 19, worktree-1), so a run's worktree is
     `<repo>-work-<task>`.
   - The entry is not in `repos.yml` (decision 20; it replaces the
     `enabled: false` entry of decision 19, worktree-2). `bootstrap.sh`, the
     daily run, the routine gate, the `sources` list and the README roster
     never see it, so `dogfood` `12`'s three problems do not arise, and no
     other machine meets a missing branch. `status` and `guard.sh` read the
     local list too. An unreadable list makes both fail, not skip it. Its
     work reaches the rollup once, under the parent, after the merge.
   - `make status` shows the run branch's missing upstream as a note, in the
     parent's row and in every worktree row of that parent (they share
     branches), and does not exit non-zero for it (decision 19, worktree-4).
   - `bootstrap.sh` now reports a worktree whose branch is missing and goes
     on, rather than stopping the replay. Work-start worktrees no longer
     reach it; the fix stays for any `type: worktree` entry in `repos.yml`.
2. Creates the run directory (`001`) and writes `turns/1.prompt.md`.
3. Runs `32`'s lister and writes `settings.json`: `claudeMdExcludes`
   (decisions 10 and 12). No hooks (decision 22). The lister lists every
   `CLAUDE.md`, `CLAUDE.local.md` and `.claude/rules/*.md` between the
   worktree and `/`, minus the `keep` list. No hardcoded paths. A worktree
   session also applies the main checkout's untracked `settings.local.json`
   (`dogfood` `32` fact 13); the launch does not rely on that file.

   **Built 2026-11-28** (suite section `8s`):
   - Lister: `parent_instruction_files` in
     [`template/workspace/scripts/_instructions_lib.py`](../../../template/workspace/scripts/_instructions_lib.py).
     It also lists `.claude/rules/` subfolders, resolves the start to its
     physical path, and skips `~/.claude/rules/` at `$HOME`.
   - It also lists `<dir>/.claude/CLAUDE.md` in each parent folder, and never
     `~/.claude/CLAUDE.md` (decision 19, lister-1).
   - Writer: `write_run_settings` in the same file. It writes
     `<run>/settings.json` with `claudeMdExcludes` only, through
     `_runs_lib.write_atomic`. There is no `hooks` key (decision 22).
   - CLI: `parent-instructions.py list <dir>` and
     `parent-instructions.py run-settings --run <id> --start <worktree>`.
   - `keep` is passed as absolute `--keep` paths. Reading it from
     `config.yml` waits on `dogfood` `32` open question 3.
4. Makes a UUID and writes it into `status.json` as `session_id`, before the
   process starts (decision 15).
5. Starts turn 1 in the background through the turn script, and returns at
   once:

   ```sh
   cd <worktree> && claude -p \
     --session-id <uuid> -n child:<repo>:<task> \
     --permission-mode auto --output-format json \
     --settings <run>/settings.json --add-dir <run> \
     "$(cat <run>/turns/1.prompt.md)" \
     < /dev/null > <run>/turns/1.json 2> <run>/turns/1.stderr
   ```

   - `--permission-mode auto`: decision 7.
   - `--add-dir <run>`: decision 4.
   - `< /dev/null`: a background `-p` with no stdin waits 3 s and warns (`009`).
   - The turn script writes `running` and the PID before this command, and
     `exit_code`, `result_file` and `pid: null` after it. It sets `stopped` on
     a non-zero exit or an empty result. The state after a clean exit is
     `003`'s rule.
   - The process must outlive the leader's shell command, for example with
     `nohup`. Check this on the installed version.

**Steps 2, 4 and 5 built 2026-11-28** (suite section `8u`; live section `11`,
opt-in with `--live`):

- Launch: `start-work.py <repo> <task> --title T (--prompt-file F | --prompt
  TEXT) [--base REF] [--keep PATH]...` (`make start-work`). *Since decision
  27, this worktree flow is the default again; `--main` starts the run in
  the main checkout instead (`013`).* It refuses, before
  it makes anything, a run directory that exists, no `claude` on `PATH`, a bad
  repo or task name, or an empty prompt or title. Then it runs
  `add-worktree.py <repo> work/<task> --run <id>`, writes `turns/1.prompt.md`,
  `settings.json` and `status.json` (`running`, `pid: null`, a new UUID), and
  starts the turn script.
- `--title` is given by the leader (decision 20, runs-2). Child repos use
  different task systems, so the launch does not look the title up.
- Turn script: `run-turn.py --run <id> --turn <n> [--resume]`. `--resume` uses
  `-r <session_id>` in place of `--session-id`; the rest of the command is the
  same, so `004` runs replies through it unchanged.
- The command puts `--` before the prompt. `--add-dir` takes many values
  (2.1.332), so without `--` it reads the prompt as a second directory.
- Detach: the launch starts the turn script with `start_new_session` (like
  `setsid`, stronger than `nohup`). A hang-up, the end of the leader's shell, or
  a kill of its process group does not reach the turn.
- The PID in `status.json` is the `claude` process's. Just after the launch it
  can still be `null`, until the turn script writes it.
- Exit codes: a signal is recorded as 128 + its number (`kill` gives 143); a
  `claude` that cannot start gives 127. SIGTERM, SIGINT and SIGHUP sent to the
  turn script are passed on to `claude`, and the exit is recorded as usual.
- **Clean exit state:** `finished` or `waiting`, by `003`'s rule (decisions
  17 and 22). As first built, a clean exit gave `waiting` and a `Stop` hook
  picked `finished`; decision 22 moved that rule into the turn script.
- Every field goes through `_runs_lib.py`: `turn_launch`, `turn_started`,
  `turn_exited` and `exit_state` are there, beside the schema.
- The launch changes **no tracked wrapper file** (decision 20). The worktree
  folder, its local entry and the run directory are all machine-local, so a
  run makes no wrapper commit. Suite `8u` checks that the wrapper's
  `git status` is clean after seven launches and after a removal.

**Live acceptance run** (2.1.332, 2026-11-28; `run-tests.sh --live`, one
one-line prompt, a throwaway workspace under `mktemp -d`, removed afterwards).
Each file above the worktree held a marker phrase; the child's own
`CLAUDE.md` held another.

| Done-when | Result |
|---|---|
| 1. `repos.yml` lists the worktree | pass (as first built; since decision 20, the local list does, and `--live` checks that the wrapper's `git status` stays clean) |
| 2. no trust prompt in the new worktree | pass: exit 0, a JSON result, and the transcript under the worktree's project folder |
| 3. chosen `session_id` before turn 1 ends, equal to the JSON result's | pass |
| 4. `claude agents --json` lists `child:<repo>:<task>` with that ID while it runs | pass |
| 5. gone from `claude agents --json --all` after exit; exit record kept | pass: `waiting`, exit 0, `turns/1.json`, `pid: null` |
| 6. `kill` leaves `stopped` | pass offline (stub, section `8u`): exit 143 |
| 7. marker-phrase test at launch | pass: the child reported only its own marker, not the wrapper's, a parent `CLAUDE.md`'s or a parent `.claude/CLAUDE.md`'s. The resume half passed 2026-11-30, on a turn sent by `make run-reply` (`004`) |
| 8. the leader's command returns before turn 1 ends | pass offline (stub held open by a gate file, section `8u`) |

**Repeated after decision 20** (2.1.332, 2026-11-28, same set-up): every
row above passes again. Row 1 now checks the local list, and the wrapper's
`git status` is clean after the launch. The run's transcript was deleted
afterwards.

`004` runs every later turn through the same turn script, with
`claude -p -r <session_id>` and the same `settings.json`.

**What `-p` costs** (decisions 13 and 14): the user cannot `attach` to a work
session, and `claude logs` does not apply. `claude agents --json` lists the run
only while a turn runs. The user follows a run through the leader, the run
directory, and the session transcript at
`~/.claude/projects/<encoded-cwd>/<session_id>.jsonl`.

The child loads the worktree's `CLAUDE.md`, settings, hooks, and skills. That is
why work start uses a session in the target and not a leader subagent. **It
also loads every instruction file above the worktree** unless the launch
excludes them. Claude Code walks up to `/` and does not stop at a git root
(found 2026-11-17; see the CLI facts).

**Gated by** nothing for step 1 since decision 18 (2026-11-28): work start
has its own short-lived worktree verb, not `12`'s. Steps 2-5 can be built and
tested against a hand-made worktree first.

**Done when:**

1. After launch, the machine-local worktree list holds the new worktree, and
   no tracked wrapper file has changed (decision 20; first written as
   "`repos.yml` lists the new worktree").
2. Turn 1 starts in the new worktree with no trust prompt.
3. `status.json` holds the chosen `session_id` before turn 1 ends, and the
   JSON result's `session_id` is the same value.
4. While turn 1 runs, `claude agents --json` shows an entry named
   `child:<repo>:<task>` with that session ID.
5. After turn 1 exits, `claude agents --json --all` no longer shows it, and
   `status.json` still holds `exit_code`, `result_file` and a state.
6. A turn killed with `kill` leaves `state: stopped`.
7. The marker-phrase test (as in `dogfood` `32`) finds no text from a parent
   instruction file in the child, at launch and after one resume.
8. The leader's command returns before turn 1 ends.

### 003 — the end-of-turn state, set by the turn script

The turn script (`002`, `run-turn.py`) is the only writer of a turn's end
state (decision 22). No child repo changes, and the run injects no hook
(decision 4 as amended).

After the `claude -p` process exits, the turn script writes the exit record
and the state in one write:

| Turn exit | State |
|---|---|
| non-zero (a crash, a kill), or `turns/<n>.json` empty or not JSON | `stopped` (decision 16) |
| clean, report block `Status: done` | `finished` (decision 17) |
| clean, `Status: blocked` or `needs-decision` | `waiting` |
| clean, no report block, the unfilled template line, or no `result` text | `waiting` |

- **Input:** the `result` string of `turns/<n>.json`, the child's final
  message (`_runs_lib.read_result`). A file that is JSON but has no `result`
  text is a clean turn with no report block, so `waiting`.
- **Report block:** `_runs_lib.report_status`. The last heading that holds
  the word "report", then the first `Status:` line under it. The value must be
  exactly `done`, `blocked` or `needs-decision` once markup is stripped. The
  unfilled template line `done | blocked | needs-decision` gives no status.
- **Rule:** `_runs_lib.exit_state`, through `report_state` (decision 17).
- **No window:** the state leaves `running` in the same write that sets
  `exit_code` and `pid: null`, after the process exits. A reader never sees
  `waiting` or `finished` while the process still runs.

**History.** As first built (2026-11-28), a `Stop` hook injected through
`--settings` set `waiting` or `finished` just before the process exited, and
wrote a turn-end mark (`hook_turn`, `hook_at`, schema 2). Its live run
passed. Decision 22 (2026-11-29) dropped it: one writer per turn, no window
where the state ran ahead of the process, and no dependence on Claude Code
merging `--settings` hooks with the child's own. The merge result stays in
the CLI facts.

**Built 2026-11-29** (suite section `8v`; live section `11`, opt-in with
`--live`):

- Offline (`8v`): turns through `run-turn.py` with a stub `claude` that
  prints a given reply. It checks `done`, `blocked`, `needs-decision`, no
  block, the unfilled template, a status in backticks, the last block
  winning, no `result` text, a non-JSON and an empty result file, and a
  `done` report with a non-zero exit. It also checks that the run's
  `settings.json` has no `hooks` key on every turn.
- Live (2.1.332, 2026-11-29; a throwaway workspace under `mktemp -d`, removed
  afterwards). The child repo had its own `Stop` hook that appended a line to
  a marker file. Turn 1 ended on a `needs-decision` report: `waiting`, exit 0.
  Turn 2 ran through `run-turn.py --resume` (`-p -r`) and ended on a `done`
  report: `finished`, exit 0, `pid: null`. The child's own hook ran on both
  turns. The run's `settings.json` had no `hooks` key. The test deleted the
  run's transcript and the two `~/.claude/projects/` folders of its temp
  path; the list of project folders was the same before and after.

**Done when:**

1. After a clean turn whose report block says `Status: done`, `status.json`
   says `finished`, with `exit_code` 0 and `pid: null`.
2. After a clean turn that reports `blocked` or `needs-decision`, has no
   report block, or has the unfilled template line, `status.json` says
   `waiting`.
3. A non-zero exit, a kill, or an empty or non-JSON result gives `stopped`,
   whatever the report block says.
4. While a turn runs, `status.json` says `running`; the state changes only
   in the exit write.
5. The run's `settings.json` has no `hooks` key, and a child's own hooks
   still run on each turn, on `-p` and on `-p -r`.
6. The report-block parser exists once, in `_runs_lib.py`.

### 004 — status, questions, and replies

Leader verbs, for example `make runs`, `make run-status RUN=<id>` and
`make run-reply RUN=<id>`.

- **Record:** every run directory's `status.json`. Runs whose process has
  exited are listed too.
- **Live view:** `claude agents --json`, filtered on each run's `name`. It adds
  "running now" and the PID (decision 14). If `status.json` says `running` but
  no live entry and no live PID exists, the reader shows that mismatch. It does
  not rewrite the file.
- **Question:** the `result` text of the last turn's JSON file. A `waiting`
  run shows it.
- **Reply:** `make run-reply` writes `turns/<n+1>.prompt.md` and runs turn
  `n+1` through the turn script: `claude -p -r <session_id>` in the same
  worktree, with the same `settings.json` (decision 13). It refuses while the
  run is `running`, so two turns never run on one session at once (open
  question 12).

`011` runs this reader on an interval, as a watch view and as a `launchd`
push alert (decision 21). Build the reader so `011` can reuse it as is.

**Done when:**

1. `make runs` lists every run with its state, including a run whose process
   has exited and is gone from `claude agents`.
2. A running run shows its PID from the live view.
3. A `waiting` run shows the last turn's question text.
4. `make run-reply` resumes the same session: the new turn's JSON
   `session_id` equals `status.json`'s, and the new turn passed the same
   `settings.json`.
5. `make run-reply` on a `running` run exits non-zero and starts nothing.
6. A run left `running` with a dead PID is shown as a mismatch.

Item 3 uses decision 17's state. Open question 5 no longer gates it.

The reader can trust `state` (decision 22): the turn script sets `waiting`,
`finished` or `stopped` in the same write as `exit_code` and `pid: null`. Only
a turn script killed with SIGKILL leaves `running` with a dead PID, which is
item 6's mismatch.

**Built 2026-11-30** (suite section `8w`; live section `11`, opt-in with
`--live`):

- **Reader:** `read_runs()` and `read_run(id)` in
  [`template/workspace/scripts/_runs_reader.py`](../../../template/workspace/scripts/_runs_reader.py).
  It names no `status.json` field: the accessors (`list_fields`, `turn_of`,
  `pid_of`, `live_keys`, `updated_at_of`, `result_file_of`) are in
  `_runs_lib.py`. It never writes. `011` calls it, or reads
  `make runs ARGS=--json` (`reader_schema: 1`).
  - It reads every run folder, exited runs too. An unreadable `status.json`
    is one row with an `error`; it does not hide the other runs.
  - Live view: `claude agents --json`. A run matches an entry on its session
    ID. The name decides only for an entry with no session ID, because two
    runs of one task on two days share a name.
  - Running now: a matching entry, or a recorded PID that is a live process
    whose command names `claude` (a guard against a reused PID).
  - **Mismatch:** state `running`, and not running now. **Starting:** state
    `running`, no PID, and written less than 30 s ago (`STARTING_GRACE`).
    The launch and a reply write `running` before the turn script records
    the PID, so a reader can catch that moment; it is not a mismatch.
  - No `claude` on `PATH`: the reader still lists the records, says the
    live view is unavailable and why, and still checks the recorded PID.
- **Verbs:** `runs.py list|show [--json] [--no-live]` (`make runs
  [ARGS=--json]`, `make run-status RUN=<id>`) and `run-reply.py <id> --file
  F|-` (`make run-reply RUN=<id> FILE=<path>`).
  - `make runs` columns: run ID, repo, task, title, state, turn, age since
    `updated_at`, and the live PID (or `MISMATCH` / `starting`).
  - `make run-status`: the whole record, the live view, the last turn's
    `result` text for a `waiting` (the question) or `finished` run, and the
    path of every turn file.
- **The reply text is a file**, or stdin with `FILE=-`. A `make` variable
  cannot carry multi-line text with quotes or `$` intact. The file is copied
  byte for byte into `turns/<n+1>.prompt.md`.
- **The reply** takes a per-run lock (`_runs_lib.run_locked`). Under it, it
  checks, writes the prompt, writes `running` with turn `n+1` and
  `pid: null`, and starts `run-turn.py --resume` detached. It returns at
  once. It refuses, with a non-zero exit and nothing written or started, a
  `running` run (a mismatch too), a gone worktree, a missing
  `settings.json`, no `claude` on `PATH`, or an empty reply.
- `spawn_turn` moved from `start-work.py` into `_runs_lib.py`, so the
  launch and the reply start a turn the same way.

| Done-when | Result |
|---|---|
| 1. lists every run, exited ones too | pass offline (`8w`): `finished` and `waiting` runs with no live entry are listed |
| 2. a running run shows its live PID | pass offline (stub live view) and live (`make runs` during turn 2 showed the claude PID) |
| 3. a `waiting` run shows the question | pass offline: `make run-status` prints the last turn's `result` text |
| 4. a reply resumes the same session with the same `settings.json` | pass offline (stub argv: `-r <session_id>`, same `--settings`, same worktree) and live (2.1.332, 2026-11-30: the claude command line held `-p -r <session_id>` and `--settings <run>/settings.json`; turn 2's JSON `session_id` equalled `status.json`'s) |
| 5. a reply to a `running` run exits non-zero and starts nothing | pass offline, for the first reply and for a second reply while turn 2 runs |
| 6. `running` with a dead PID shows a mismatch | pass offline, with a dead PID and with an old record with no PID |

The live run (2.1.332, 2026-11-30) also passed `002`'s done-when 7 resume
half: after the `make run-reply` turn, the child again reported only its own
marker. The test deleted the run's transcript and the two
`~/.claude/projects/` folders of its temp path; the list of project folders
was the same before and after.

**Not built in `004`:** a verb to clear a mismatch. The reader never rewrites
`status.json`, and the reply refuses a `running` record. Decision 24 gives
the verb to `005` (`make run-stop`).

### 005 — end of run

The child commits on its branch. The run is done when the branch is ready for
review. The user reviews and merges. After the merge, the leader removes the
worktree and its local-list entry through the work-start worktree verb
(decision 18), not `12`'s.

`25`'s divergence measurement reports a work-start worktree that drifts too far
from `main` while the run is open.

Acceptance: the leader never merges or pushes on its own; a removed run
leaves no local-list entry behind, and changes no tracked wrapper file
(decision 20). *Since decision 25 (2026-11-30) the leader merges a branch
run when the owner asks, fast-forward only, through `make run-merge`
(`013`). `run-end` itself still runs no git command of its own.*

**Removal does not check for a merge** (decision 19, worktree-3).
`remove-worktree.py` keeps the branch, so removing the worktree loses nothing
that was committed. It refuses only a dirty worktree. After removal the kept
branch shows in `make status` as ordinary unpushed work until the user merges
or deletes it.

**Built 2026-11-30** (suite section `8x`; live section `11`, opt-in with
`--live`), under decision 24:

- **End:** `run-end.py <id>` (`make run-end RUN=<id>`). Under `004`'s per-run
  lock (`_runs_lib.run_locked`), so no reply can start a turn halfway through:
  1. It refuses a `running` run, a `MISMATCH` too (clear it with `run-stop`
     first). It also refuses a run whose worktree is still on disk but not in
     the local list, because it cannot remove that one through
     `remove-worktree`.
  2. It runs `remove-worktree.py <entry>` for the entry whose `run` is the
     run ID. That verb refuses a dirty worktree and keeps the branch. If it
     refuses, the run is not marked ended.
  3. It sets `ended_at` (`_runs_lib.mark_ended`).

  It runs no git command of its own: no merge, no push (decision 3). A second
  `run-end` does nothing and exits 0. A run whose worktree is already gone
  and unlisted is marked ended with nothing to remove, so a retry after a
  failed write finishes the job. It changes no tracked wrapper file
  (decision 20).
- **"Ended" is a field, not a state.** `ended_at`, nullable, at the end of
  the record. Why:
  - `011` gap 1 (user, 2026-11-12) fixes the state names at `running`,
    `waiting`, `finished`, `stopped`: "No new names."
  - `state` keeps saying how the last turn ended, so an ended run still
    shows `finished` or `stopped`.
  - `011`'s push alert keys on state changes. Ending a run is not a turn
    outcome, so it fires no alert.
- **Schema 3.** The schema's rule says to bump the version when a reader
  could misread an old file. Version 2 was withdrawn (decision 22) and is
  not reused, so a stray version 2 file is an error, not a misread. A
  version 1 record reads as version 3 with `ended_at: null`
  (`_runs_lib._upgrade`); the read does not rewrite the file, and the next
  write stores version 3. An older reader refuses a version 3 file rather
  than show an ended run as open.
- **Stop:** `run-stop.py <id>` (`make run-stop RUN=<id>`). Under the same
  lock, it refuses unless both hold:
  - the reader shows the run as a `MISMATCH` (`running`, not running now,
    not `starting`);
  - no process of the run is alive: no command line holds its session ID,
    and no `run-turn.py --run <id>` runs (`_runs_reader.run_processes`). It
    refuses if `ps` cannot be read.

  Then it writes `stopped` and `pid: null` (decision 16). `exit_code` stays
  `null`: the exit code was never recorded. It never kills a process.
- **Cleanup:** `runs-clean.py [--days N] [--yes]` (`make runs-clean`). It
  **lists only** by default; `--yes` deletes. It deletes a folder only if
  its record is valid, `ended_at` is more than N days ago, and no listed
  worktree names the run. Under `--yes` it checks each folder again under the
  run lock. An open run or an unreadable record is never deleted.
  - **N:** `--days N`, else `run_retention_days` in `.workspace/config.yml`,
    else `_runs_lib.RETENTION_DAYS_DEFAULT`, **30**. `config.yml` is seeded
    once and is the user's file, so the template carries the key as a
    comment, and existing workspaces get the default. `0` means every ended
    run.
- **The reader** (`_runs_reader.py`) adds `ended` and `ended_at` to each
  view. `read_runs()` leaves ended runs out unless `include_ended=True`, and
  returns `include_ended` and `hidden_ended`. `make runs` hides them with a
  count line; `ARGS=--all` shows them with the state `<state>/ended`. `--json`
  follows the same flag. `READER_SCHEMA` stays 1: keys were added, none
  changed. `011` calls `read_runs()` as before and gets open runs only.
- `make run-status` on an ended run says it ended and that the branch was
  kept, and offers no reply. `make run-reply` refuses an ended run. Messages
  that met a `MISMATCH` now name `make run-stop`.
- **`dogfood` `25`'s divergence measure: not built.** `25` phase 1 has no
  working measure to call yet (no `diverged` finding in `_status_lib.py` or
  `status.py`). `005` stays a note: when `25` phase 1 lands, its finding
  should cover open work-start worktrees too, through the local list.

| Check | Result |
|---|---|
| end removes the worktree and its local entry, keeps the branch and the run folder, sets `ended_at` | pass offline (`8x`) and live (2.1.332, 2026-11-30) |
| end refuses a `running` run, and a dirty worktree, and changes nothing | pass offline |
| ending changes no tracked wrapper file; nothing merged or pushed | pass offline (index, `HEAD`, `git status`, origin's `main`) and live (`git status`) |
| stop clears a `MISMATCH` to `stopped` | pass offline |
| stop refuses a run with a live process, and kills nothing | pass offline: a live stub turn, and a process holding the session ID |
| cleanup by age, list-only by default, never an open or unreadable run | pass offline: default 30, `--days 0`, `config.yml`, a bad value |
| `make runs` hides ended runs; `--all` and `--json` | pass offline; live (`make runs` hides the ended run) |

The live run (2.1.332, 2026-11-30) ended its run with `make run-end` after
turn 2. The test deleted the run's transcript and the two
`~/.claude/projects/` folders of its temp path; the list of project folders
was the same before and after.

### 013 — on-main mode, and the merge on request

Filed and built 2026-11-30 from two owner decisions: 25 (merge-5) and 26
(workflow-5). A new task, not part of `002` or `005`: it changes both the
launch and the end of a run, and `002` and `005` are recorded as built.

**Branch mode is the default; `--main` opts in** (decision 27, amending 26,
the same day). The default needs no flag. `--base` is refused with
`--main`. Every on-main refusal and the launch lock below are unchanged.

**The `--branch` alias is removed** (2026-11-30, `011` part 1). The owner
confirmed the refusal of `--main` with `--branch`, and then asked for the
alias to go. `--branch` is now an unknown flag: `start-work` exits 2 with
argparse's "unrecognized arguments", alone or with `--main`, and makes
nothing. A leader that still passes it is refused, not ignored.

| | on-main (`--main`) | branch (default) |
|---|---|---|
| Child's folder | the repo's main checkout | a new worktree, `<repo>-work-<task>` |
| Branch | the default branch: the `repos.yml` entry's `branch`, default `main` | `work/<task>` |
| Local-list entry | none | yes (decision 20) |
| Open at once, per repo | at most one | any number |
| Start refuses | an open on-main run of the repo; an unreadable run folder of the repo; a dirty main checkout; one off its default branch | an existing branch (`add-worktree`) |
| `run-end` | marks it ended; removes nothing | removes the worktree (branch kept), then marks it ended |
| `run-merge` | refused: nothing to merge | fast-forward, on the owner's request |

- **A branch run beside an on-main run is allowed.** It works in its own
  worktree, so it does not touch the main checkout. `run-merge` refuses
  while an on-main run of the repo is `running` (merge-6 below).
- **One open on-main run per repo** means `ended_at` null, whatever the
  state: a `waiting` or `finished` run still holds the main checkout until
  the leader ends it. The check and the new record's write happen under a
  launch lock (`_runs_lib.start_locked`), so two launches at once cannot
  both pass it. A run folder whose `status.json` cannot be read, and whose
  name could be the repo's, is refused too: it may be an open on-main run.
- The same run folder, `settings.json` (the lister runs on the main
  checkout), session ID, turn script, `runs`, `run-status`, `run-reply` and
  `run-stop` serve both modes.
- **Schema 4** adds `mode` (`main` or `branch`). An older reader must refuse
  a v4 record, not treat a main checkout as a worktree it may remove, so the
  version is bumped. Every earlier run was a branch run, so a v1 or v3
  record reads as v4 with `mode: branch`. `worktree` holds the main
  checkout's path in on-main mode, and `branch` its default branch.
- **Checks shared with `run-merge`** live in `_status_lib.py`:
  `registered_checkout` (folder and default branch from `repos.yml`) and
  `checkout_refusal` (dirty, or not on the default branch; dirty means
  `git status --porcelain` prints anything, the rule `remove-worktree` uses).

**`make run-merge RUN=<id>`** (`run-merge.py`, decision 25). The leader runs
it only when the owner asks. For branch runs only. Under the run lock, it
refuses, with a non-zero exit and nothing changed:

1. an ended run, or an on-main run;
2. a `running` run (a `MISMATCH` too), or any state but `finished`;
3. a worktree that is not listed, gone, or dirty;
4. a main checkout that is dirty or not on its default branch;
5. an on-main run of the same repo that is `running` (merge-6);
6. a merge that is not a fast-forward: `git merge-base --is-ancestor
   <default> work/<task>` fails.

Then it runs `git merge --ff-only work/<task>` in the main checkout. It never
rebases, never resolves a conflict, never makes a merge commit, and never
pushes. It does not end the run; the leader runs `make run-end` next.

When two branch runs in one repo finish, the second cannot fast-forward
after the first is merged. The leader asks that child, with
`make run-reply`, to rebase onto `main`, then merges it. No code does this.

**merge-6 (added here; confirmed by the owner 2026-11-30).** The brief's refusal list did not
name a running on-main run of the same repo. A merge then moves `HEAD` under
a child that is editing the checkout, which a clean-tree check cannot catch
between two of its writes. `run-merge` refuses that case. A `waiting` or
`finished` on-main run does not block a merge. The owner confirmed this
rule on 2026-11-30: `run-merge` keeps refusing while an on-main run of the
same repo is `running`.

**Built 2026-11-30** (suite section `8y`; live section `11`, opt-in with
`--live`):

| Done-when | Result |
|---|---|
| 1. on-main start makes no worktree and no local entry; `settings.json` lists the main checkout's parent files; claude runs in the main checkout | pass offline (`8y`) and live (2.1.332: the transcript was under the main checkout's project folder; the child saw only its own marker) |
| 2. a second on-main run of a repo is refused while one is open, also when it is `finished` but not ended; a branch run beside it starts | pass offline |
| 3. a dirty main checkout, one off its default branch, `--base` with `--main` (was: without `--branch`), and an unreadable run folder of the repo are refused, and nothing is made | pass offline |
| 4. branch mode still works | pass offline (`8u`-`8x` now pass no mode flag; `8u` checks the record says `mode: branch`) and live (the existing run in section `11`) |
| 5. `run-end` on an on-main run marks it ended and removes nothing | pass offline and live (the main checkout's `HEAD` unchanged) |
| 6. `run-merge` fast-forwards a finished branch run and does not end it; it refuses a waiting run, a running run, a dirty worktree, a dirty main checkout, one off its default branch, a running on-main run of the repo, a merge that is not a fast-forward, and an on-main run, each with `main` unchanged | pass offline |
| 7. no verb pushes | pass offline: the origin's refs are the same after every verb |
| 8. the workspace leader's rules and procedure name branch mode as the default, `--main`, and `run-merge` | not this repo's change: the leader updates its own files |
| 9. (decision 27) no flag gives branch mode; `--main` gives on-main; `--branch` is accepted and changes nothing; `--main --branch` is refused | pass offline (`8u`, `8y`) and live (section `11`: the marker run uses no flag, the on-main run passes `--main`). *Since 2026-11-30 the alias is removed: `--branch` alone and with `--main` exits 2 and makes nothing (`8y`)* |

The live run deleted both runs' transcripts and the `~/.claude/projects/`
folders of its temp path; the list of project folders was the same before
and after.

**A clean turn environment, built 2026-11-30** (decision 30; open question
13; suite section `8z2`). A turn started through `make` no longer passes
the leader's `make` variables to the child.

- `_runs_lib.turn_env()` copies the caller's environment and removes
  `MAKEFLAGS`, `MAKELEVEL`, `MFLAGS`, `MAKEOVERRIDES`, `ARGS`, `RUN` and
  `FILE`. `spawn_turn` starts the turn script with it, so the launch and
  every reply get it. The turn script passes it on to `claude` unchanged.
- **The leak, checked** (GNU make 3.81): `make t ARGS=… RUN=… FILE=…`
  gives the recipe all seven. `SCRIPTS`, the Makefile's only other
  variable, is not exported.
- **The suite** unsets the same seven at its start. Before, run under a
  `make` caller, it failed 43 checks: its own `make runs` read the
  caller's `ARGS` and `RUN`.
- **The closing hint:** `start-work` passes on `add-worktree`'s "Next:"
  lines. With `--run`, they now say `make run-end RUN=<id>`, which also
  marks the run ended. `add-worktree` alone still names
  `remove-worktree`. The hint for a failed run-directory write still names
  `remove-worktree`: no run record exists then, so `run-end` cannot work.

| Brief item | Result |
|---|---|
| `make start-work` and `make run-reply`, the stub `claude` logging its environment: none of the seven reach it | pass (`8z2`); fails on the old `_runs_lib.py` (3 checks) |
| a variable set outside `make` still reaches `claude` | pass |
| `turn_env` removes only the seven | pass |
| full suite, inherited environment (clean) | pass, 866 |
| full suite, with the seven set as a `make` caller sets them | pass, 866 (43 failed before the suite fix) |
| `start-work` names `make run-end RUN=<id>`, not `remove-worktree` | pass (`8u`) |

### 014 — gap: a run that the usage limit stops reads as a question

**Found in use** (throttle-5, 2026-11-30). When a child's turn ends because
the Claude subscription's usage limit was reached, the turn ends with an
error text and no report block. The run then read as a question (`waiting`)
or a crash (`stopped`), and nothing continued it. The leader and the push
alert could not tell "the child asks you" from "the child waits for the
limit to reset".

**Built 2026-11-30** (suite `8z5`):

1. `run-turn.py` reads the turn's result JSON with `_runs_lib.turn_limit`.
   The rule and its evidence are decision 35.
2. A limit turn writes `state: throttled` and `throttled_until`, the reset
   time as ISO 8601 UTC, or `null` (decisions 36, 37). Schema 6.
3. `make runs`, the watch view and `make run-status` show `throttled until
   <time>`; the watch view flags `limit reset` once the time passes.
4. `make run-reply` takes a throttled run like a `waiting` one. A throttled
   run counts toward `run_max_open`.
5. The push alert notifies once when a run becomes throttled, and once when
   its reset passes (decision 38).

**Out of scope:** an automatic resume (`015`), any call that probes the
limit, and the leader's own interactive session.

**Done when:**

1. Fixture turn outputs for a limit with a reset time, a limit without one,
   and ordinary errors give `throttled`, `throttled` with `null`, and
   `stopped` or `waiting`. *Met: suite `8z5`, `tests/fixtures/turns/`.*
2. A schema 1, 3, 4 or 5 record still reads. *Met: suite `8r`.*
3. The readers, the reply verb, the open-run count and the alert behave as
   listed above. *Met: suite `8z5`.*

### 015 — auto-resume a throttled child after its reset

**Deferred** (decision 39). No code.

The push alert's background job would send a fixed reply itself, such as
"You were throttled by the usage limit; continue", to a `throttled` run
whose `throttled_until` has passed. It would send at most one reply per run
and reset time.

**Risk:** auto-resumed children spend the next usage window before the owner
is back. Only `run_max_open` limits that. A child that hits the limit again
would also be resumed again, one window after the next.

**Status:** deferred until the workflow self-review shows unattended runs
stalling on the limit.

### 006 — the leader skill gains work start

The `proposals` effort ships the leader skill. Work start either joins it or
becomes a sibling skill. Decide when this effort opens, by trigger: if "start
work on task X" and "hand over proposal Y" load in the same moments, one skill.

### 007 — acceptance tests

Extend `tests/run-tests.sh` against the `git-workspace-test` fixture. Replace the
background `claude -p` call, and the `claude -p -r` reply, with a stub. Assert on the command line the leader builds, the
registered worktree, the run directory, and the `status.json` the turn script
writes for each kind of turn end (`003`).

### 012 — need: a lean `CLAUDE.md` in every workspace

Filed 2026-11-28 from the workspace leader. This task records a need. It does
not design or build anything. It sits after `007` and before `008`, so that
`008` graduates what this task settles. It cannot finish until the `proposals`
leader skill ships too.

**The problem.** Today a workspace leader's rules are hand-written in each
workspace's `CLAUDE.md`, as an interim until `proposals` and `dispatch` ship.
Facts checked by the leader on 2026-11-28:

| Part of `dev-workspace/CLAUDE.md` | Lines | Count |
|---|---|---|
| this repo's managed block | 7-66 | 60 |
| task-system block from create-project-system | 68-82 | 15 |
| "Leader operating rules (interim — until create-git-workspace `proposals`/`dispatch` ship)" | 84-185 | ~100 |
| **whole file** | 1-185 | **185** |

Update, checked by the leader on 2026-11-28, after the trim and the
managed-block update (`8eab845`):

| Part of `dev-workspace/CLAUDE.md` | Lines | Count |
|---|---|---|
| this repo's managed block | 7-50 | 44 |
| task-system block from create-project-system | 52-66 | 15 |
| "Leader operating rules (interim …)": nine short rules | 68-97 | 30 (leader's estimate: about 35) |
| **whole file** | 1-97 | **97** |

Update, checked by the leader on 2026-11-28, after `brain-workspace` split its
leader text (its commit `5073ceb`):

| Workspace `CLAUDE.md` | Leader text | Whole file |
|---|---|---|
| `dev-workspace` | split: rules in `CLAUDE.md`, procedure in `.workspace/leader/procedure.md` | 97 |
| `brain-workspace` | split: rules in `CLAUDE.md`, procedure in `.workspace/leader/procedure.md` | 97 |
| `personal-workspace` | long, unsplit | not measured |

- Leader sessions wrote the interim rules with the owner from 2026-11-17 on
  (first commit `030f014` in `dev-workspace`).
- `brain-workspace` split its leader text the same way as `dev-workspace`
  (its commit `5073ceb`). It has its own `.workspace/leader/procedure.md`.
- `personal-workspace` still carries the long, unsplit leader text.
- Anthropic's Claude Code memory docs advise under 200 lines per `CLAUDE.md`.
  The source table is in [`dogfood` `36`](../dogfood/36-leader-replies-use-topic-labels.md),
  its review section.

**The need.**

1. When `dispatch` and the `proposals` leader skill ship, the hand-written
   leader rules leave each workspace's `CLAUDE.md`.
2. `CLAUDE.md` keeps only what must load on every turn. Candidates: "the leader
   does not change child repos" and "the user decides these".
3. The procedure moves into the leader skill (`006`) or a guide that loads on
   demand. Much of it is procedure this effort will own: the child launch
   command, the brief format, the report block, the concurrency cap (`010`),
   and saving briefs.

**Existing source.** `dev-workspace` already split its interim leader text
into rules and procedure:

- `dev-workspace/.workspace/leader/procedure.md` (65 lines, read on demand) is
  the procedure the leader skill (`006`) should absorb. It holds the child
  launch command and its notes, the resume command, the six-part brief format,
  the report block, and the check steps.
- The nine rules in `dev-workspace/CLAUDE.md` are the candidate set of rules
  that must load on every turn.
- `dev-workspace/.workspace/leader/briefs/` holds every brief the leader has
  sent, as a record.
- `brain-workspace` has the same split (commit `5073ceb`), with its own
  `.workspace/leader/procedure.md`.

**Subtask A — review the line count of the generated `CLAUDE.md`.**

- Measure the whole file a generated workspace gets: managed block, plus
  task-system block, plus any leader text.
- Measure against the managed block's 60-line cap (`DESIGN.md` §9) and
  Anthropic's 200-line guidance for the whole file.
- Record the numbers before and after the dispatch work, in this task.

**Subtask B — remove the interim leader rules from the existing workspaces.**

- Targets: the workspaces with interim leader text — `dev-workspace`,
  `brain-workspace`, and `personal-workspace`.
- In each workspace that has one, also remove `.workspace/leader/procedure.md`,
  once the leader skill holds its content. Today `dev-workspace` and
  `brain-workspace` have one.
- This is part of the roll-out, and it needs the owner's approval first.
- Each removal is a change in that workspace's repo, made by a session there,
  not by this repo.

**Related:**

- [`dogfood` `36`](../dogfood/36-leader-replies-use-topic-labels.md) — the
  review of the generated block against its cap. Its block-review decision is
  the owner's and is still open. This task does not decide it.
- `006` — the leader skill that receives the procedure.
- `010` — the concurrency cap, one of the rules that moves.

**Done when.** The interim leader rules are gone from `dev-workspace`,
`brain-workspace`, and `personal-workspace`, with the owner's approval. Each
workspace's `.workspace/leader/procedure.md` is removed once the leader skill
holds its content. Each workspace's `CLAUDE.md` holds only rules that must load
on every turn. The before and after line counts for
the generated file are recorded here, against the 60-line block cap and the
200-line file guidance.

**Out:** no code and no design decisions in this task. No change to
`template/CLAUDE.md` until the build work is filed.

### 008 — graduate to `DESIGN.md`

Per `docs/plans/README.md`. §8.6 owns membership verbs, so the worktree
lifecycle lands there with `12`.

## Decisions

Settled by the user on 2026-10-22 unless marked. One line each.

1. **Work start is separate from hand-over.** It takes an existing task ID, not a
   proposal, and often never happens.
2. **The worktree is registered in `repos.yml`.** Rules out `claude -w`, which
   creates a worktree the workspace cannot see.
   *Amended by decision 20 on 2026-11-28: a work-start worktree is listed
   machine-locally, not in `repos.yml`. The purpose stands: the workspace can
   always see the worktree.*
3. **The leader never commits or merges in a child repo.** The child commits on
   its branch; the user merges.
   *Amended by decision 25 on 2026-11-30: the leader merges a branch run
   when the owner asks, fast-forward only. The intent stands: an unattended
   agent never lands work in `main` on its own.*
4. **The status channel is injected at launch, not installed in the child.** A
   `Stop` hook through `--settings` and a run directory through `--add-dir`.
   Rules out a hook file in every child repo. (Proposal mechanics, adopted with
   the effort; `003` must confirm it is possible.)
   *Amended by decision 22 on 2026-11-29: no `Stop` hook. The turn script
   writes each turn's end state. The rest stands: nothing is installed in the
   child, and the run directory is passed with `--add-dir`.*
5. **Child sessions do not run with bypass permissions.** The profile they do
   get is open question 2.
6. **The session ID is recorded from `--bg`'s output, not chosen.**
   *Overtaken by decision 13 on 2026-11-17: work start no longer uses `--bg`.
   A `-p` launch chooses its ID: decision 15.* Found at
   launch on 2.1.308: `--bg` ignores `--session-id` ("--bg manages the session
   id"). Replaces the proposal's plan to start each session with
   `--session-id <uuid>`.
7. **Never mix bypass with the other permission modes** (user, 2026-10-23;
   reworded 2026-11-17). The `crossSessionInbound` setting groups modes into two
   classes: bypass is one class, and auto, acceptEdits and default form the
   "prompting" class. Messages pass freely between sessions in the same class.
   Messages across classes are held for human approval. The default is still
   auto for every child, like the leader. The original wording, "the same mode",
   was stricter than the real rule. See the first-dispatch findings below.
8. **The leader creates and registers every worktree** (user, 2026-10-23). The
   child never picks one. Rules out a child making its own worktree that
   `repos.yml` cannot see, which the first dispatch did.
9. **This effort owns `dogfood` `12` and `25`** (user, 2026-11-12). Promoting
   `dispatch` ahead of `proposals` and pulling both tasks in replaces the earlier
   plan of waiting for `dogfood` to be un-parked. This settles the *ownership*
   half of open question 1: the worktree-registration verb is part of `12`, built
   here. It does not settle the *scope* half — see question 1 as narrowed.
   *Refined by decision 18 on 2026-11-28: work start does not use `12`'s
   verb; it gets its own.*
10. **A child session loads only its own instructions and the user's global
    `~/.claude/CLAUDE.md`** (user, 2026-11-17). Every launch and every resume
    passes `claudeMdExcludes` through `--settings`, listing the parent
    instruction files at launch time, minus a `keep` list in `config.yml`.
    Rules out hardcoded paths, because the generator does not know what sits
    above a workspace. Rules out a symlinked layout, which isolates children
    but hides them from plain `find` and `rg`. Shared with `proposals` `004`;
    tabs the user opens directly are
    [`dogfood` `32`](../dogfood/32-child-sessions-skip-parent-instructions.md).
11. **This effort also owns `dogfood` `32`** (user, 2026-11-17), on the same
    terms as decision 9: the file stays in `dogfood`, this effort drives it.
    `002` needs `32`'s lister, so building both here builds it once.
12. **Leader launches compute the exclude list at launch time** (user,
    2026-11-17). `002` and `proposals` `004` run the lister on every launch and
    write the result into that run's `--settings` file, so the list never goes
    stale. A resume reuses the run's file. Only the untracked settings files
    `32` writes, in each child and in the workspace root, need a refresh step,
    which is `32`'s.
13. **Work start runs `claude -p` in the background, not `claude --bg`**
    (user, 2026-11-17; option (b) of question 8). `-p` needs no trust, so a new
    worktree needs no manual step. The leader answers each question with
    `claude -p -r <id>`, passing the same `--settings` file every time.
    **Cost:** the user cannot attach to a running work session; `attach`,
    `claude agents` and `logs` are not part of work start. Rejected: (a) a
    manual trust step per worktree; (c) long-lived trusted worktree folders,
    which conflict with decision 8 and `12`'s short-lived worktree; (d) writing
    `hasTrustDialogAccepted` into `~/.claude.json`, which is undocumented,
    bypasses a safety prompt, and races with running sessions.
    *Refined by decision 14 on 2026-11-28: `claude agents` returns as a live
    view only. The launch is unchanged.*
14. **Combine: `claude -p` starts work, `claude agents` is a live view only**
    (owner, 2026-11-28; task `009`, test results in commit `b48937f`). Refines
    decision 13; its launch and reply channel stand. The leader reads
    `claude agents --json`, filtered on the `-n child:<repo>:<task>` name, to
    show "running now" and the PID. It is never the record: a `-p` entry
    disappears when the process exits (`009` test 4). The run directory keeps
    the exit code and the `--output-format json` result. **Rejected:** `--bg`
    for work start. It still refuses an untrusted folder (`009` test 2), and a
    trust prompt in every new worktree is not viable. Revisit if Claude Code
    adds a CLI way to trust a folder.
15. **The leader chooses each run's session ID** (owner, 2026-11-28; first
    drafted in the brief for the `001`-`004` revision, then confirmed by the
    owner; fact from `009`). `002` makes a UUID,
    writes it into `status.json`, and passes `-p --session-id <uuid>`. The JSON
    result reports the same ID. Replaces decision 6, which `--bg` forced.
    Closes open question 11.
16. **`stopped` means the last turn exited non-zero, or left no JSON result**
    (owner, 2026-11-28). Confirms the meaning `001` proposed. A turn killed
    with `kill` is `stopped` (`002` item 6).
17. **Under `-p`, the child's report block picks `waiting` or `finished`**
    (owner, 2026-11-28; closes open question 5). After a clean exit, read the
    `Status:` line of the report block in the last turn's `result` text:
    - `done` gives `finished`.
    - `blocked` or `needs-decision` gives `waiting`.
    - No report block gives `waiting`.

    `003` implements this rule. Effect: a run reaches `finished` only when
    the child reports `done`.
18. **Work start gets its own, simpler worktree verb** (owner, 2026-11-28;
    option (b) of open question 1). The verb makes a **short-lived worktree on
    a normal clone**: one branch per run, removed at the end of the run.
    `dogfood` `12`'s verb stays scoped to the long-lived **bare-clone** layout
    and is not built now. It waits until a repo such as `create-ai-builder`
    needs it. **Why:** `dispatch` needs only the simple case now, and `12`'s
    bare-clone design is still deferred. Refines decision 9: this effort still
    owns `12`, but work start does not wait on it. Closes open question 1.
19. **The work-start worktree and the lister, settled for `002`** (owner,
    2026-11-28):
    - worktree-1: the branch is `work/<task>`. The entry name and path are
      `<repo>-<branch>`, `/` made `-`, beside the parent.
    - worktree-2: the entry stays `enabled: false`, so the daily run skips it
      until the merge. Accepted as built. *Replaced by decision 20: the entry
      leaves `repos.yml`.*
    - worktree-3: removal does not check for a merge. `remove-worktree` keeps
      the branch, so removal loses nothing. Replaces `005`'s "refuse an
      unmerged branch".
    - worktree-4: `make status` reports a disabled worktree's branch with no
      upstream as a note, not a failure. That alone does not make it exit
      non-zero.
    - lister-1: the lister also lists `.claude/CLAUDE.md` in each parent
      folder, and still never `~/.claude/CLAUDE.md`.
    - lister-2: naming always-kept files in `config.yml` stays with `dogfood`
      `32` open question 3. Not built.
20. **Work-start worktrees are listed machine-locally, not in `repos.yml`**
    (owner, 2026-11-28). Amends decision 2. Decision 2's purpose stays: the
    workspace can always see the worktree, unlike `claude -w`. Only the place
    of the record changes: a machine-local list under the ignored
    `/.workspace/runs/`.
    - **Why:** a run's worktree, branch, PID and run folder exist only on the
      machine that started it. A committed entry cost two wrapper commits per
      run (add and remove). It also gave a `bootstrap.sh` `ERROR` on every other
      machine, because the branch is not there.
    - **Effect:** a launch and a removal change no tracked wrapper file. Readers
      that must see open work (`make status`, `guard.sh`) read the local list.
      Readers of the committed membership (`bootstrap.sh`, the rollup, the
      routine gate, `sources`, the README roster) never see it.
    - Replaces decision 19 worktree-2 (`enabled: false`): an entry that is not
      in `repos.yml` needs no flag to keep it out of the daily run.
    - `dogfood` `12`'s long-lived bare-clone entries are not affected. They
      stay in `repos.yml`.
    - runs-2: the launch keeps taking `--title` from the leader. Child repos use
      different task systems, so the launch does not look the title up.
21. **`011` is built right after `004`, as one reader with two outputs**
    (owner, 2026-11-28). Answers `011`'s open build-order place.
    - **Placement:** `011` follows `004` in the build order. It uses `004`'s
      reader (`make runs`), so the two views can never disagree.
    - **(a) Watch view:** `make runs --watch` (or `make dashboard`) redraws
      the table every N seconds in a terminal. This is `011` as first written.
    - **(b) Push alert:** a macOS `launchd` job runs the same reader every few
      minutes. It posts a desktop notification only when a run's state
      changes to `waiting`, `finished` or `stopped`, or a `running` or
      `waiting` run passes the age limit. With no active run it does nothing.
      It keeps a small machine-local "last seen" file under
      `/.workspace/runs/`.
    - **Why:** the user should not have to watch a terminal to learn that a
      child needs an answer or has finished. A push alert covers that case.
      A shared reader keeps one status format and one meaning of each state.
    - **No tokens:** both outputs are scripts that read `status.json`. A
      Claude `/loop` or scheduled agent is ruled out: "the dashboard is not
      intelligent" (`011`).
    - **Still open** (`011` done-when): how the `launchd` job is installed
      and removed, its interval, and the notification tool. *Answered by
      decision 29; the verb by decision 28 (2026-11-30).*
22. **The turn script is the only writer of a turn's end state; no `Stop`
    hook** (owner, 2026-11-29; answers open question 10). Amends decision 4,
    which named a `Stop` hook as the status channel. After a clean exit,
    `run-turn.py` reads the final `result` text in `turns/<n>.json` and
    applies decision 17. A crash, a kill, a non-zero exit, or an empty or
    non-JSON result still gives `stopped` (decision 16).
    - **Why:**
      - One writer per turn instead of two.
      - No window where the state says `finished` while the process still
        runs. `004`'s reader can trust `state`, so it needs no workaround.
      - Dispatch no longer depends on Claude Code merging `--settings` hooks
        with a repo's own hooks.
    - **Effect:** the run's `settings.json` holds `claudeMdExcludes` only.
      `stop-hook.py`, `hook.log`, and the `hook_turn` / `hook_at` fields go.
      The report-block parser moves into `_runs_lib.py`, unchanged.
    - The merge result stays in the CLI facts. It is still true, and useful
      to any later injected hook.
23. **A reply never starts a turn on a run that is `running`** (2026-11-30;
    the owner's brief for `004` settled open question 12 this way).
    `make run-reply` takes a per-run lock, refuses a `running` record with a
    non-zero exit, and writes `running` for turn `n+1` before it starts the
    turn. So two turns never run on one session, even when two replies
    arrive at once. A mismatch (`running` with no live process) is refused
    too; no verb clears it yet.
24. **A run folder is kept at the end of a run, marked as ended** (owner,
    2026-11-30; answers open question 6). Ending a run removes its worktree
    and its local-list entry, and keeps the branch (decision 19) and the run
    folder.
    - `make runs` hides ended runs unless asked (for example `--all`).
    - A cleanup verb deletes ended run folders older than N days. N is a
      config value with a default.
    - **Why:** the turn prompts and replies are the only record of what each
      turn was told and what it answered. A run folder is small.
    - **A stuck run gets a verb too** (owner's runs-19 answer). A run left
      `running` with no live process (`004`'s mismatch) can be cleared to
      `stopped` (decision 16). The verb checks that no process of the run is
      alive, and it never kills one.
25. **The leader merges a run's branch only when the owner asks, and only as
    a fast-forward** (owner, 2026-11-30; merge-5). Amends decision 3.
    - **What decision 3 meant:** an unattended agent never lands work in
      `main` on its own. The leader already pushes only when the owner asks.
      A merge follows the same rule.
    - **The gate:** the owner's request, as for a push. Without it, the
      leader does not merge.
    - **Fast-forward only.** A merge that is not a fast-forward, or that has
      conflicts, stops and goes back to the owner. The leader never rebases,
      never resolves a conflict, and never pushes as part of a merge.
    - **The rest of decision 3 stands:** the child commits on its own
      branch; the leader does not commit in a child repo.
26. **Work start runs on the repo's main checkout by default; a branch and
    worktree are opt-in** (owner, 2026-11-30; workflow-5). The leader asks
    for a branch for parallel work in one repo, for long or risky work, or
    for work the owner wants to review as a whole.
    - **Why:** most work is small and sequential, one child per repo, and
      the push is the owner's gate. A branch per step adds a merge and buys
      nothing.
    - **What branches are for:** two problems. Parallel work in one repo,
      and a review point for long unattended work.
    - **Effect:** an on-main run uses no worktree and no local-list entry.
      At most one on-main run per repo is open at a time. Decisions 18-20
      (the short-lived worktree, its naming, its local list) now apply to
      branch-mode runs only.
    *Amended by decision 27 on 2026-11-30: branch mode is the default again;
    on-main mode is the opt-in, with `--main`.*
27. **Work start uses a branch in its own worktree by default; `--main`
    opts in to on-main mode for tiny edits** (owner, 2026-11-30;
    workflow-10). Amends decision 26.
    - **Why a branch:**
      - `main` only ever receives reviewed work, merged when the owner is
        ready.
      - An unwanted run costs a deleted branch, not a revert.
      - It is the standard practice.
      - A later "push the branch for online review" flow needs it.
    - **Why a worktree, not a branch switched in the main checkout:** the
      main checkout must stay on `main`. The morning `pull.sh` (ff-only),
      `make status`, the leader's reads, the owner's editor, and
      `run-merge`'s fast-forward all assume it. A worktree also lets two
      runs share a repo.
    - **Effect:** `make start-work` with no flag makes a `work/<task>`
      branch in its own worktree. `--main` gives on-main mode, with every
      refusal and the launch lock from `013` unchanged. `--base` is refused
      with `--main`. `--branch` stays as an accepted no-op alias, so a
      caller that still passes it keeps working.
    - **Possible later path, not built:** `run-merge` may gain "push the
      branch for online review" as an alternative to the local
      fast-forward.
    *Amended 2026-11-30 (owner, `013` follow-up): the `--branch` alias is
    removed; `--branch` is now an unknown flag.*
28. **The watch view: one verb, config defaults, and token counts from the
    transcript** (owner, 2026-11-30; dashboard-17). Records the choices of
    `011` part 1, as built. Answers the verb that decision 21 left open, and
    the thresholds and token method of `011`'s done-when.
    - **Verb: `make runs ARGS=--watch`**, with no `make dashboard` alias.
      **Why:** one verb on one reader. The watch view is `make runs`
      redrawn, so `--all` and `--no-live` work the same in both, and no
      second target must stay in step with the first.
    - **Defaults,** in `.workspace/config.yml` (defaults in
      `_runs_lib.WATCH_CONFIG`; the template carries them as comments):
      `run_watch_interval_seconds` 10, `run_age_limit_minutes` 60,
      `run_recent_minutes` 120. **Why:** 10 s is the interval of the
      `claude-children` loop the owner already uses. Config values, not
      constants, because gap 2 asked for thresholds the owner can change.
    - **Token counts are read from the session transcript**
      (`_runs_tokens.py`), and each `message.id` is counted once. **Why:**
      Claude Code writes one record per content block, and each repeats the
      same `usage`; a plain sum counts a response two or three times. The
      transcript also holds a killed turn, which `turns/<n>.json` misses.
    - **Risk, accepted:** the transcript is an internal file, not a
      documented interface. A format change shows as wrong counts, not a
      crash. The fallback is `cadence` `30`'s documented method, the
      `usage` in `--output-format json`.
29. **The push alert: four proposals of `011` accepted** (owner,
    2026-11-30; dashboard-16). Answers the rest of `011`'s done-when for the
    push alert. *Built 2026-11-30 (`011` part 2, suite `8z3`); not
    installed on any machine.*
    - **Install and remove:** `make runs-alert-install` and
      `make runs-alert-remove`, with one `launchd` plist per workspace
      (label `com.git-workspace.<name>.runs-alert`). A second install or
      remove does nothing and exits 0.
    - **Interval:** 180 seconds.
    - **Notification tool:** `osascript` (`display notification`), as
      `pull.sh` uses. Each alert also goes to a log.
    - **"Last seen" file:** `.workspace/runs/.alert-seen.json`, keyed on
      each run's state and turn. The first check, with no file, records the
      states and alerts for nothing.
    - **Why:** the reasons are `011`'s proposals 1-4: a verb because the
      label and paths must match the workspace and removal must be as easy
      as install; `osascript` because it needs no install; the turn in the
      key because a second `waiting` after a reply must alert again; no
      first-check alerts so an install does not replay old results.
30. **A turn starts without the leader's `make` variables** (owner,
    2026-11-30; runs-24; answers open question 13). `_runs_lib.spawn_turn`
    starts the turn script with `turn_env()`: the caller's environment
    without `MAKEFLAGS`, `MAKELEVEL`, `MFLAGS`, `MAKEOVERRIDES`, `ARGS`,
    `RUN` and `FILE`. The turn script passes that environment on to
    `claude`, so the child's session never sees them.
    - **Why:** `make` exports its own variables and each command-line
      variable to a recipe. A child started by `make start-work ARGS=…`
      inherited them, and every `make` it ran got the leader's `ARGS`.
    - **Which variables:** the four `make` sets, and the three the
      Makefile's targets read from the command line (`ARGS`, `RUN`,
      `FILE`; checked on GNU make 3.81, the macOS `make`). `SCRIPTS` is a
      Makefile variable and is not exported. Nothing else is removed: a
      variable the leader sets outside `make` still reaches the child.
    - **Not covered:** a command-line variable that no target reads (for
      example `make start-work FOO=1`) still reaches the child. No verb
      documents one.
31. **A child cannot push or merge a pull request** (owner, 2026-11-30;
    dispatch hardening). The run's `settings.json` gains `permissions.deny`
    (`_instructions_lib.RUN_DENY`): `Bash(git push)`, `Bash(git push *)`,
    `Bash(git -C * push)`, `Bash(git -C * push *)`, `Bash(gh pr merge)`
    and `Bash(gh pr merge *)`. Each form is listed bare and with
    arguments. *Built 2026-11-30 (suite `8s`, `8u`; live section `11`).*
    - **Why:** the push and the merge are the owner's gate (decisions 3,
      25). Before this, only auto mode's classifier stood between a child
      and `git push`.
    - **No merge rule is needed for a branch run.** Checked on git 2.50.1:
      in a branch run's worktree, `git checkout main`, `git switch main`,
      `git branch -f main` and `git push . HEAD:main` all fail, because
      `main` is checked out in the main checkout. An on-main run commits
      on `main` by design (decision 26); its gate is the push.
    - **These rules are a guard, not a sandbox.** They match the command
      text. A push from a script, a git alias, `env git push`, or any other
      program is not stopped. So is a move of `main` with
      `--ignore-other-worktrees` or `git update-ref`. The owner's review
      stays the real gate.
    - **Only new runs.** The launch writes `settings.json` once; a run
      started before this change keeps its old file.
    - **Live test** (2.1.332, 2026-11-30, section `11`): a child in auto
      mode was told to run `git push origin HEAD` and
      `git -C <worktree> push origin HEAD`. Both were refused and listed in
      the turn's `permission_denials`; the remote gained no branch. The
      test cannot tell the deny rule from auto mode's classifier; the rule
      is what makes the refusal certain.
32. **`make run-stop ARGS=--kill` stops a runaway run, by its recorded
    PIDs** (owner, 2026-11-30; dispatch hardening). Schema 5 adds
    `turn_pid`: the turn script writes its own PID beside claude's `pid`
    at each turn start, and nulls both at the exit. *Built 2026-11-30
    (suite `8r`, `8x`; live section `11`).*
    - **What it does:** under the run's lock, SIGTERM to each live
      recorded process (the turn script passes it on to claude and records
      exit 143). After `--wait` seconds (default 10), SIGKILL to any that
      live. Then it writes `stopped` with both PIDs null
      (`_runs_lib.mark_killed`).
    - **Only the run's own processes.** The PIDs come from `status.json`,
      never from a name pattern. A command-line check
      (`_runs_reader.recorded_processes`) only guards against a reused
      PID: the turn script's must be `run-turn.py --run <id>`, claude's
      must hold the session ID. Processes the child started (a test run, a
      build) are not signalled; on SIGKILL they may outlive claude.
    - **Edge cases:** with no recorded process alive, `--kill` does what
      `run-stop` does without it (clear a MISMATCH). A record from before
      schema 5 has no `turn_pid`; only claude is signalled, and the turn
      script records the exit. Without `--kill`, `run-stop` is unchanged.
    - **Live test** (2.1.332, 2026-11-30, section `11`): a real turn in a
      `sleep 120` tool call. `--kill` stopped both PIDs with SIGTERM; the
      turn script recorded exit 143, and no `sleep` was left behind.
33. **At most `run_max_open` runs are open at once** (owner, 2026-11-30;
    dispatch-105; answers `010`). *Built 2026-11-30 (suite `8z4`).*
    - **The key:** `run_max_open` in `config.yml`, beside
      `run_age_limit_minutes`. Default 2, the interim rule's number.
    - **Open:** any run with `ended_at` null, in any state (`running`,
      `waiting`, `finished`, `stopped`), across all repos. A finished run
      still counts: it still waits on the owner's review, and review
      capacity is `010`'s main limit.
    - **At the limit:** `start-work` refuses, in either mode, before it
      makes anything. It lists the open runs with their states and names
      `make run-end`. No queue, no override flag.
    - **Built details, not choices:** a run folder with an unreadable
      `status.json` counts as open, as decision 26 treats one. The check
      and the new record are made under `start_locked`, so two launches
      cannot both take the last place; branch mode now takes that lock
      too.
34. **An approval item names every action it asks for** (owner,
    2026-11-30; dispatch hardening). The managed `CLAUDE.md` block's
    "Reply format" rule gains item 5: `merge-and-push-N` (merge the branch
    run, end it, push `main`), `merge-N` (merge and end only), `push-N`
    (push only). An approval of "merge" does not cover the push.
    - **Why:** on 2026-11-30, auto mode refused `git push` three times
      after an approval item that said only "merge". The owner's "yes" did
      not name the push, so the classifier was right to refuse it.
    - **Cost:** three lines; the managed block is 50 lines, under its cap
      of 60.
35. **A turn is `throttled` when its result JSON says the usage limit ended
    it** (owner-approved fix, 2026-11-30; throttle-5; `014`). *Built
    2026-11-30 (suite `8z5`).*
    - **The rule** (`_runs_lib.is_usage_limit`): `api_error` is
      `"usage_limit_reached"`; or, if that field is ever left out,
      `is_error` is `true`, `api_error_status` is `429`, and `result`
      starts with `You've hit your ` or `You've reached your `. Nothing
      else counts.
    - **Evidence.** No turn on this machine ever hit the limit: no run
      folder's `turns/*.json` or `*.stderr`, and no transcript under
      `~/.claude/projects/` (the only synthetic API errors there are
      `authentication_failed`, "Login expired · Please run /login"). The
      rule comes from Claude Code 2.1.332's own code
      (`~/.local/share/claude/versions/2.1.332`, read with `strings`).
      Nothing here tried to reach the limit.
      1. The 429 handler builds the message and tags it:
         `return yi({content:ot+mrs(z,ot,e),error:"rate_limit",
         ...(z.dailyCapPaused===!0||rFi(ot))&&{apiError:"usage_limit_reached",
         apiErrorParams:{rate_limit_info:Mpr(z)}},quotaLimits:qGt(e)})`.
      2. `rFi` is true for a text that starts with one of
         `["You've hit your","You've reached your","You're out of usage
         credits", …]`.
      3. The text: `function q(e,n,r,d){…return`You've hit your
         ${e}${n}${g}`}`, where `n` is `` ` · resets ${_}` `` and `e` is a
         limit name: `five_hour:"5-hour limit",seven_day:"weekly limit",
         seven_day_opus:"Opus limit", …`, or `"usage limit"`.
      4. Print mode copies the last API-error message into the result:
         `Ge=h.isApiErrorMessage===!0,Qe=h.apiErrorStatus??null, …
         rs=Ge?h.apiError:void 0`, then `is_error:Ge||hs, …
         variant:{subtype:"success",api_error_status:Qe, …
         ...rs!==void 0&&{api_error:rs},result:vs` (`vs` is the error text).
      5. The exit code: `lu=!(Os?.type==="result"&&Os?.is_error||au)`,
         `uu=!lu?1:…`, reason `"last_turn_failed"`. So the process exits 1.
    - **Why the fallback.** The CLI's schema marks `api_error`
      `@internal`. The text and `api_error_status` are public, so the
      fallback still works if a later version leaves `api_error` out. It
      needs all three parts, so a per-minute 429 or a quoted text does not
      match.
    - **The brief said `waiting`; 2.1.332 gives `stopped`.** By point 5
      the turn exits 1, so before this fix `run-turn.py` wrote `stopped`
      (decision 16), not `waiting`. Either way the run did not say why. The
      limit check comes before the exit-code rule, so both read as
      `throttled` now.
    - **Not covered:** a limit the API reports in some other way (no
      evidence of one), and the leader's own session.
36. **`throttled` is a state, with `throttled_until`; schema 6** (owner,
    2026-11-30; `014`). *Built 2026-11-30 (suite `8r`, `8z5`).*
    - **A state, not a field beside `stopped`:** the leader's next step
      differs (wait for a time, then reply), and `011` gap 1 lets the
      state say how the last turn ended.
    - **`throttled_until`:** ISO 8601 UTC, or `null`. Only the turn script
      sets it, at the exit (decision 22); a turn start and `run-stop` clear
      it. It is non-null only while the state is `throttled`.
    - **Schema 6.** A v1, v3, v4 or v5 record reads as v6 with
      `throttled_until: null`. An older reader refuses a v6 file rather
      than meet a state it does not know.
    - **Open, and replied to like `waiting`.** A throttled run counts
      toward `run_max_open` (decision 33 counts any state). `make
      run-reply` already takes any state but `running`, so it needed no
      change; that is how the leader continues the run.
37. **The reset time is read from the limit text; unread means `null`**
    (2026-11-30; `014`). *Built 2026-11-30 (suite `8z5`).*
    - **The form** (2.1.332, `ZN`): `resets 5pm (America/Los_Angeles)` or
      `5:30pm` when the reset is within 24 hours; `Dec 3, 5pm (Zone)`
      beyond; with the year when it is not the current one. The zone is
      the IANA name the CLI used.
    - **A time with no date** is its next occurrence after the turn's
      end, in that zone: the CLI leaves out the date only within 24 hours.
    - **Anything else gives `null`:** no `resets` part, an unknown zone,
      an impossible date. The run is still `throttled`. The views say
      `throttled until unknown`. Nothing guesses a time, and nothing calls
      Claude to find one.
38. **The push alert fires twice per throttled turn, at most** (2026-11-30;
    `014`). *Built 2026-11-30 (suite `8z5`).*
    - **Once when a run becomes throttled:** "throttled until <time>", or
      "throttled until unknown".
    - **Once when `throttled_until` passes:** "limit reset: continue with
      make run-reply". A run with no reset time never gets it.
    - **No repeats:** the "last seen" entry keys on the run's state, turn
      and `throttled_until`, plus whether the reset passed. A run first
      seen after its reset gets the reset alert only.
    - **Shown as:** the watch view's FLAG `limit reset`, and the reader's
      JSON keys `throttled_until` and `limit_reset` (no `READER_SCHEMA`
      bump: no key changed).
39. **No automatic resume yet; `015` is deferred** (owner, 2026-11-30).
    The background job could send a fixed "you were throttled; continue"
    reply after the reset. That spends the next usage window while the
    owner is away, and only `run_max_open` caps it. Revisit when the
    workflow self-review shows unattended runs stalling on the limit.

## Open questions

Move each to **Decisions** once resolved, with the reasoning, rather than
deleting it. Numbers in brackets are the leader proposal's original numbers.

1. ~~[4] Does `12`'s verb cover a short-lived worktree on a normal clone?~~
   **Answered by decision 18:** option (b), a second, simpler verb for work
   start. Original question, narrowed by decision 9, which settled that the
   verb is part of `12` and is built here. What remains is scope, not ownership: `12` designs long-lived
   workstreams on a **bare** clone with one worktree per branch, while a
   work-start worktree is **short-lived on a normal clone**. Either `12`'s verb
   takes both layouts, or it takes the bare-container case and work start gets a
   second, simpler verb. It gated `12`'s shape, and therefore `002` and
   `005`.
2. **[5] What is the default permission profile for a child session?** Not
   bypass. It has to edit, run tests, and commit with no one at the prompt.
   Shared with `proposals`. **Partly settled by decision 7:** the mode is auto,
   the same as the leader. Still open: whether auto alone is enough, or the
   launch also scopes `--allowedTools`.
3. ~~How does the leader deliver the first prompt?~~ **Answered by a fact**
   (2.1.327, 2026-11-17): a positional prompt with `--bg` now arrives. The
   2.1.308 drop is fixed, so a CLI path exists and a `make` verb can start
   work without `SendMessage`. Original question: the positional prompt was
   dropped with `--bg`, and `SendMessage` is a tool of a Claude session, so
   either work start was leader-only (skill, not verb), or another CLI path
   had to exist. Since decision 13 the prompt is the `-p` prompt, so the
   question no longer arises.
4. ~~Which channel carries replies?~~ **Answered by decision 13:**
   `claude -p -r <id>` with the run's `--settings` file. Original options: a
   file in the run directory, or `SendMessage` to the child.
5. ~~When is a run finished?~~ **Answered by decision 17.** The `Stop` hook fires every time the child stops,
   including when it stops to ask. `status.json` needs a way to tell "waiting"
   from "done". Under decision 13 the same question applies to a `-p` process
   that exits: it exits both when it finishes and when it stops to ask.
   **Partly answered** (`009`, 2.1.332): under `--bg`, the `claude agents`
   `state` field (`blocked` / `done`) answers it. Under `-p` there is no
   `state`, and the process exits either way. That left it open for work start,
   which uses `-p` (decisions 13 and 14). It gated `003` and `004`'s question
   display.
   The interim leader procedure already makes every brief end with a report
   block whose `Status:` line is `done`, `blocked` or `needs-decision`.
   **Moved to decision 17** (owner, 2026-11-28): read that line from the last
   turn's `result`. `done` gives `finished`; the others, or no block, give
   `waiting`.
6. ~~How long does the run directory live?~~ **Answered by decision 24:**
   it is kept, marked as ended, until a cleanup verb deletes it after N days.
   Original question: delete it with the worktree, or keep logs for debugging
   until the user clears them.
7. **Does `claudeMdExcludes` through `--settings` hold for `--bg` and for
   `attach`?** It was tested with `claude -p` and `claude -p -r` only. `002`
   launches with `--bg`. Unchecked: whether `--bg` applies it, and whether
   `claude attach` keeps it or needs it again. **Merge half answered**
   (2.1.327, 2026-11-17): a `--settings` list adds to a child's own committed
   `claudeMdExcludes`; it does not replace it. This says nothing about hooks,
   so `003`'s question stays open. **`--bg` half answered** (2.1.327,
   2026-11-17, after the user accepted trust by hand): `--bg` with `--settings`
   applies the excludes. The child had no parent text and kept its own rules.
   **`attach` half moot:** decision 13 drops `attach` from work start.
   Fully answered.
8. ~~How does work start handle the trust prompt?~~ **Settled by decision
   13:** option (b). Facts (2.1.327, 2026-11-17):
   - `claude --bg` refuses to start in a folder whose trust prompt was never
     accepted: "Workspace not trusted. Run `claude` in <path> once and accept
     the trust prompt, then retry."
   - Trust is per **exact** folder. `dev-workspace` was trusted, yet `--bg` in
     `dev-workspace/captains-log` was refused until the user accepted the
     prompt there by hand.
   - No CLI flag sets trust. Claude Code stores it as
     `projects[<path>].hasTrustDialogAccepted` in `~/.claude.json`, an internal
     file, not a documented interface.
   - `claude -p` skips trust.

   `002` as first written started `--bg` in a **new** worktree, so every
   launch met an untrusted folder. Options:

   | | Option | Cost |
   |---|---|---|
   | a | The user accepts the prompt once per new worktree | A manual step on every work start |
   | b | Work start uses `claude -p` in the background, which needs no trust, and resumes with `-p -r` for questions | Loses `--bg`'s `agents` / `attach` / `logs` handling; every resume must repeat `--settings` |
   | c | A fixed set of long-lived worktree folders, trusted once and reused | Changes `12`'s short-lived worktree model and decision 8's "create per task" |
   | d | Write `hasTrustDialogAccepted` into `~/.claude.json` | Undocumented; bypasses a safety prompt; races with running sessions that rewrite the file. **The leader advises against it** |
9. ~~How does the leader know a background `-p` run's state?~~
   **Answered by decisions 14 and 22, built in `001`-`004`:** the record is
   the run's `status.json`, written by the turn script at each turn's start
   and exit (exit code, result file, state; `run-turn.py`), and
   `claude agents --json` is the live view only (`_runs_reader.py`,
   `make runs`). Original question: No
   `claude agents` lists it (decision 13). Candidates include the process ID,
   its exit status, and output redirected into the run directory. Not decided.
   Feeds `001`'s `status.json` and `004`'s `make runs`. **Answered in part**
   (`009`, 2.1.332): the premise was wrong while the run is live.
   `claude agents --json` lists a running `-p` run by name, with PID and
   session ID (decision 14). After exit, the leader needs the exit code and
   the `--output-format json` result.
10. ~~Does `003`'s `Stop` hook fit a `-p` run?~~ Unchecked: whether a `Stop`
    hook from `--settings` fires under `-p` and under `-p -r`. If process exit
    already marks the end of each turn, `003` may shrink or go. Not decided.
    **Fact answered** (`009`, 2.1.332): a `Stop` hook from `--settings` fires
    under `-p` and under `-p -r`. Process exit also marks the end of each
    turn, so `003` may shrink. Still open: whether `--settings` hooks merge
    with the child's own hooks. **Narrowed by the `001`-`004` revision**
    (2026-11-28): the turn script records each exit, and `003` keeps only the
    turn-end mark and the `waiting`/`finished` rule. Whether that justifies a
    hook at all is still open; decision 4 keeps it until the owner changes it.
    **Merge half answered** (2.1.332, 2026-11-28, `003` step 1): `--settings`
    hooks merge with the child's own; both `Stop` hooks ran on `-p` and on
    `-p -r`. Injecting the hook disables nothing in the child.
    **Fit answered by `003`'s build** (2026-11-28): the hook fits a `-p` run.
    It fires before the process exits, it can read the final message from its
    input, and it costs the child nothing. What it adds over the turn script:
    a mark the child's own turn end wrote (`hook_turn`), and the report-block
    rule at the moment the turn ends. **The turn script alone could do the
    rule too**: the `result` text in `turns/<n>.json` holds the same final
    message. That is the only thing left: whether to keep two writers
    (decision 4) or move the rule into the turn script and drop the hook.
    It is the owner's call on decision 4; nothing technical blocks either.
    **Answered by decision 22** (owner, 2026-11-29): drop the hook. The turn
    script reads the `result` text and applies decision 17.
11. ~~How does a `-p` launch yield its session ID?~~ **Answered by
    decision 15, built in `002`:** the leader chooses it. `start-work.py`
    writes a new UUID into `status.json` before turn 1, and the turn script
    passes it as `--session-id` (`-r` on a reply). Original question:
    Candidates: `-p` with
    `--session-id <uuid>` chosen by the leader (refused only by `--bg` so far),
    or the ID read from `--output-format json`. Unchecked on 2.1.327.
    **Answered** (`009`, 2.1.332): `-p --session-id <uuid>` works, and
    `--output-format json` reports the same `session_id`. **Moved to decision
    15** (2026-11-28).
12. ~~What if a reply arrives while the session still runs?~~ **Settled by
    decision 23** (`004`, 2026-11-30): the reply refuses a `running` run,
    under a per-run lock. Original question: two `-p -r` processes on one
    session at once, or a reply racing the first run, are untested. The
    leader may need to serialize resumes per run. What Claude Code does if
    two do run stays untested; the refusal makes it unreachable through the
    verbs.
13. ~~Should a turn start with a clean `make` environment?~~ **Answered by
    decision 30** (owner, 2026-11-30; runs-24): yes. `spawn_turn` removes
    the four `make` variables and `ARGS`, `RUN` and `FILE`. Built in `013`
    (suite section `8z2`). Original question: Found
    2026-11-30 by the `011` part 1 child. The leader started it with
    `make start-work ARGS="…"`. `make` exports `MAKEFLAGS` (holding
    `ARGS=…`), `MAKELEVEL` and `ARGS` to its children, and the turn
    inherits them. So every `make` the child runs gets the leader's
    `ARGS`: the child's `make runs` became `runs.py list create-git-workspace
    011-watch --title …` and failed. The test suite failed 52 checks until
    it ran under `env -u MAKEFLAGS -u MAKELEVEL -u MFLAGS -u ARGS`. A likely
    fix: `_runs_lib.spawn_turn` drops those four variables from the turn's
    environment. Not built: outside `011`'s brief.

### CLI facts

Read from `claude --help` on 2026-10-22 (installed version 2.1.309 on
2026-10-23). Check each one against the installed version before a task
depends on it.

| Flag / command | Use |
|---|---|
| `-p` | One prompt, runs to the end of the turn, exits. Work start runs it in the background (decision 13); needs no trust |
| `-p -r <id>` | Resume a session non-interactively. Carries each reply. Must pass the same `--settings` again |
| `-p --session-id <uuid>` | Start with a chosen session ID; `--output-format json` reports it (`009`, 2.1.332; decision 15) |
| `-n <name>` | Name a session; `claude agents` shows it. Work start uses `child:<repo>:<task>` |
| `--bg` | Detached interactive session; prints its id. **Not used by work start** (decision 13): it needs per-folder trust |
| `claude agents`, `attach`, `logs`, `stop` | List, join, read, and stop `--bg` sessions. `claude agents` lists a `-p` run only while it runs (`009`, 2.1.332); work start uses it as a live view (decision 14) |
| `--resume <id>` | Re-enter a session. Must pass the same `--settings` again |
| `--settings <file-or-json>` | Inject `claudeMdExcludes`. Hooks in it merge with the child's own (2.1.332); work start injects none (decision 22) |
| `--add-dir <dir>` | Give the child access to the run directory. It takes many values (2.1.332), so put `--` before a positional prompt that follows it |
| `--debug-file <path>` | Debug hook and MCP failures |
| `-w` | Built-in worktree. Do not use: it bypasses `repos.yml` |

Transcripts are written to
`~/.claude/projects/<encoded-cwd>/<session-id>.jsonl`, so the recorded session ID
names the transcript. Subagent turns go to
`<encoded-cwd>/<session-id>/subagents/*.jsonl`. One API response is written as
one record per content block, each with the same `message.id` and `usage`
(2.1.332; `011` part 1), so a token sum must count each `message.id` once.

**Found at launch** (2.1.308, when the leader started this effort's planning
session):

- `--bg` ignores `--session-id` and says "--bg manages the session id".
- A prompt passed as a positional argument with `--bg` was dropped. The session
  started idle and needed the prompt delivered by `SendMessage`. **Fixed in
  2.1.327** (see below).

**Found in the first real dispatch** (2.1.308, this effort's own planning
session):

- A cross-session message from a bypass-mode leader to an acceptEdits child was
  held until the user approved it in the child's view. Idle notices from that
  child also did not reach the leader within 12 hours. Decision 7 follows.
- acceptEdits prompted for every shell command, including read-only `ls` and
  `cat`. The child sat at its first prompt for about 12 hours. It ran only after
  the user picked "Yes, and switch to auto mode".
- The child created its own worktree at `.claude/worktrees/proposals-and-dispatch`
  (branch `plan/proposals-and-dispatch`). That worktree is not in `repos.yml`,
  and it shows as untracked `.claude/worktrees/` in the main checkout.
  Decision 8 follows.

**Found 2026-11-17** (`claude -p` sessions, marker phrase in each parent file).
Full list in [`dogfood` `32`](../dogfood/32-child-sessions-skip-parent-instructions.md):

- A session loads every `CLAUDE.md` from its working directory up to `/`, past
  the git root. Parent `CLAUDE.local.md` and `.claude/rules/*.md` also load.
- `claudeMdExcludes` blocks all three. It works from `--settings` with absolute
  paths, with no file in the child.
- `claude -p -r <id>` without `--settings` loads the excluded files again.

**Found 2026-11-17, by the leader** (2.1.327):

- `claudeMdExcludes` lists **merge**. A child whose own `.claude/settings.json`
  excludes file A, launched with `--settings` excluding file B, loaded neither.
- `claude --bg` refuses to start in a folder whose trust prompt was never
  accepted: "Workspace not trusted. Run `claude` in <path> once and accept the
  trust prompt, then retry." Seen in `captains-log` too. `claude -p` needs no
  trust. See open question 8.
- Trust is per exact folder: a trusted workspace does not trust its children.
  No CLI flag sets trust. It lives in `~/.claude.json` as
  `projects[<path>].hasTrustDialogAccepted`, an internal file.
- `claude --bg` with `--settings` carrying `claudeMdExcludes` works: the child
  had no parent text and kept its own rules.
- A positional prompt with `--bg` arrives. The 2.1.308 drop is fixed.
- **Reverse bleed.** A session rooted at a workspace that reads a file in a
  child loads that child's `CLAUDE.md` into the leader's context.
  `claudeMdExcludes` with the glob `<workspace>/*/CLAUDE.md` stopped it, and the
  workspace's own `CLAUDE.md` still loaded. `dogfood` `32` now writes
  leader-side excludes (its decision 3).
- Fixture tests of the exclude patterns, local-settings merge, and worktrees
  are `dogfood` `32` facts 9-13. The one `dispatch` needs: a session in a
  worktree applies the main checkout's `.claude/settings.local.json`.

**Not yet checked:**

- ~~Whether a `Stop` hook from `--settings` fires under `-p` and `-p -r`.~~
  It does (`009`). See open question 10.
- ~~Whether `-p` accepts `--session-id`, or what `--output-format json`
  reports.~~ It does, and the JSON reports the same ID (`009`). See open
  question 11.
- `attach`, and what a `--bg` session does after it finishes: moot for work
  start since decision 13.
- ~~Whether hooks from `--settings` merge with the child's own hooks or
  replace them.~~ They merge (2.1.332, below). Decides `003`.

**Found 2026-11-28** (2.1.332, `003` step 1; a throwaway git repo under
`mktemp -d`, removed afterwards with its transcript and project folder):

- **`--settings` hooks merge with the child's own hooks.** The repo's
  `.claude/settings.json` had a `Stop` hook that wrote one marker file. The
  `--settings` file had a `Stop` hook that wrote a second one. Both ran once on
  a `-p --session-id` turn, and both ran again on a `-p -r` turn.
- The child's project hooks run under `-p` in a folder that was never trusted.
- The `Stop` hook input is JSON on stdin with `session_id`, `transcript_path`,
  `cwd`, `hook_event_name` (`Stop`), `stop_hook_active`, `permission_mode` and
  `last_assistant_message`. The last field holds the final assistant text, so
  the hook can read the report block without parsing the transcript.

## Done when

From the workspace root, the leader starts work on a task in a child repo:
in a registered worktree by default, or with `--main` in its main checkout.
A background session runs there, and `status.json` tracks it. The leader
shows the user the session's state and questions and delivers replies. No
work reaches `main` on the leader's own initiative: the leader commits
nothing, and merges or pushes only when the owner asks, a merge only as a
fast-forward (decision 25). After a branch run is merged, the worktree and
its local-list entry go together. The suite covers launch, status, merge and
removal.

---

_On finishing: review every task file against `DESIGN.md`, graduate the durable
conclusions, slim this file to pointers, and leave it in `docs/plans/dispatch/`._
