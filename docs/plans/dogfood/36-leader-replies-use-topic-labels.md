# 36 — a leader's replies name work by bare IDs and restart their lists

Status: **filed 2026-11-28**. **36.1 done 2026-11-28**: the rule is in the
managed block. **36.2 (roll-out) is open** and needs the owner's approval. The
rule below is the owner's (decided 2026-11-28). **36.3 done 2026-11-30**: topic
headings name the repo (decision 3).

## The defect

A workspace leader names work by bare task IDs and commit SHAs. It restarts its
numbered lists at 1 in every reply. So the reader cannot follow a topic from one
reply to the next.

The owner, 2026-11-28: "it is confusing to converse with you. all these commit
task numbers mean nothing to me."

The generated machinery has no leader reply rules. Each workspace writes its own
by hand. `dev-workspace/CLAUDE.md`, "Leader operating rules", rule 8, is one
example. A rule that `update.sh` delivers reaches every workspace.

## The rule (the owner's; implement it, do not redesign it)

1. Each open topic in a conversation gets a short bracketed name, for example
   `[dispatch]` or `[triage-cmd]`. The name stays the same for as long as the
   topic is open, across replies.
2. Items under a topic are numbered with the topic name: `dispatch-1`,
   `dispatch-2`. Numbers never restart within a topic. A new item gets the next
   number.
3. Name every task by a few-word title. Put its ID in parentheses only when the
   reader needs it to find the task. Never use a bare ID as the name of a thing.
4. Commit SHAs appear only in the end-of-turn table, in a last column, for
   lookup. Not in the prose.
5. The end-of-turn table's first column is the label (`dispatch-1`), and each
   row has a short title. Each "Needs your attention" item starts with its label.

## Where it goes

`DESIGN.md` §9 gives the home: the managed `CLAUDE.md` block in
`template/CLAUDE.md`. The block holds "only rules that would be *too late* if
loaded on demand". A reply-format rule applies to every reply, so a skill or the
guide would load too late. The future leader skill (`proposals` `006`) loads on
a trigger, so it is the wrong home for the same reason.

### Proposed kernel text (9 lines)

```markdown
- **Reply format.** Name things so the reader can follow them across replies.
  1. Give each open topic a short bracketed name, e.g. `[dispatch]`. Keep it while the topic is open.
  2. Number items with the topic name: `dispatch-1`, `dispatch-2`. Never restart; a new item takes the next number.
  3. Name a task by a few-word title. Add its ID in parentheses only when the reader
     needs it to find the task. Never use a bare ID as the name of a thing.
  4. Commit SHAs appear only in the end-of-turn table, in its last column. Not in prose.
  5. The end-of-turn table's first column is the label, and each row has a short
     title. Each "Needs your attention" item starts with its label.
```

## Decision needed (settled 2026-11-28; see **Decisions**)

The managed block is **60 lines today, the cap**. `DESIGN.md` §9 sets the cap,
and `tests/run-tests.sh` (section "the managed block stays a kernel") fails the
suite above it. The count includes the two marker lines. Any addition breaks the
suite.

| Option | Change | Cost |
|---|---|---|
| A. Raise the cap | `DESIGN.md` §9 and the test go to 70 | a design change; every leader turn pays ~9 more lines |
| B. Make room | move the rationale of "Name the repo before you touch it" (13 lines) to the guide, keep the rule and tag format | rewrites another rule's text; its rationale is the part that persuades |
| C. Both, smaller | a 5-line rule text and a smaller trim | the rule loses its examples |

Recommendation: **A**. The rule is always-on by nature, and B edits a rule this
task does not own. Do not build until the owner picks.

## Open questions

None open. Both moved to **Decisions**.

## Decisions

1. **Topic labels do not survive across sessions** (owner, 2026-11-28). A new
   session starts its labels again. Nothing stores them on disk.
2. **Option B, through the streamlined block** (owner, 2026-11-28). Apply the
   block in **Review of the managed block**, with this task's rule (44 lines).
   The 60-line cap stays. The "Name the repo" rationale moves to a new guide
   section, "Working across repos". The block keeps the rule and the tag format.
3. **Each topic heading names the repo** (owner, 2026-11-30, labels-5 and
   labels-6). In every reply, a topic heading is `## [<repo>] [<topic>]`. A
   topic that spans repos names each repo, or uses `[workspace]`. Labels stay
   short (`dispatch-59`), with no repo prefix. Each "Needs your attention" item
   gives the repo after the label: `**push-21 (dev-workspace):** …`. The
   end-of-turn table keeps a Repo column.
   Reason: a topic label names a topic, not a repo. When the leader works on
   several repos at once, the reader loses track of which repo a topic is about.
   The heading carries the repo once per reply, so labels stay short to type
   back.

## Subtasks

### 36.1 — the rule in the template (done 2026-11-28)

Done: the block is 44 lines; guide §9 "Working across repos" holds the moved
rationale; section 6 has the two assertions plus one for the guide section; the
full suite passes (433 passed, 0 failed, 1 skipped).

Fix (2026-11-28): the "Name the repo" example tag hardcoded `dev-workspace`; it now uses `{{WORKSPACE_NAME}}`, so each workspace's block names itself.

- Add the rule to the managed block in `template/CLAUDE.md`, under 15 lines.
- Add assertions to `tests/run-tests.sh` section 6, beside the "Name the repo"
  assertions: the block carries the rule's heading and the `dispatch-1` label
  form.
- The full suite passes, kernel-size check included.

### 36.3 — name the repo in topic headings (done 2026-11-30)

Done: the "Reply format" rule carries decision 3. Items 4 and 5 merged into one
item about the end-of-turn table, so the rule grew by 3 lines. The managed block
went from 44 to 47 lines (cap 60). The "Needs your attention" example uses
`{{WORKSPACE_NAME}}` for the repo, so each workspace's block names a repo it
has, as the 36.1 fix did for the "Name the repo" tag. Section 6 of
`tests/run-tests.sh` checks the heading form and the attention-item form.

### 36.2 — roll out (open; a later step, with the owner's approval)

- Run `update.sh` on each workspace. Each workspace commits its own update, tagged
  `[<workspace>]`.
- The owner decides whether each workspace's hand-written rule 8 then shrinks to
  a pointer. That edit is the workspace's, not this repo's.

## Acceptance

- The managed block carries the five points of the rule.
- `tests/run-tests.sh` checks for the rule, and the full suite passes.

## Out of scope

- Running `update.sh` on any workspace (36.2, later).
- The hand-written leader rules in any workspace.
- `dotfiles` and its global `CLAUDE.md`.

## Review of the managed block (2026-11-28)

A review only. Nothing here is applied. The owner chooses what to apply. The
review covers `template/CLAUDE.md`, lines 7–66 (60 lines, markers included).

**Finding:** the block can drop to 36 lines and keep every always-on rule. With
this task's rule (8 lines), it is 44 lines, under the 60-line cap. The
published guidance gives a 200-line ceiling for the *whole file*, so the full
`dev-workspace/CLAUDE.md` (185 lines) is the tighter limit, not the block cap.

### Part 1 — each element of the block

"Every turn?" means: would the rule be too late if it loaded only on demand?

| # | Element (lines) | What it says | Why it matters / evidence | Every turn? |
|---|---|---|---|---|
| 1 | Markers + heading (3) | block boundaries, title | `inject_claude_block` needs the markers (DESIGN §7.4); tests §6 grep them | yes (mechanical) |
| 2 | Maintainer comment (6) | "this block is a kernel; do not restate the guide" | for people who edit the template, not for the agent. DESIGN §9 already says the same | no |
| 3 | What this repo is (4) | a wrapper that manages a set of repos; machinery in `.workspace/` | orients the agent before it acts on the wrapper. The `.gitignore` allowlist detail is rationale (guide §1 has it). Test §6 needs the `` (`<name>`) `` form | yes, 2 lines |
| 4 | Guide pointer (4) | read the skill or guide before repo, routine, or pipeline work | the kernel-plus-guide split works only if the pointer is always loaded (DESIGN §9, commit `db8bda0`); test 8k checks it | yes |
| 5 | `cd` into the child first (5) | run git/build commands inside the child, not the wrapper root | stops a child being staged into the wrapper index (DESIGN §7.6, `guard.sh`). Needed before the command runs | yes |
| 6 | Name the repo (11) | announce cross-repo work first, tagged `[<workspace>/<repo>]` | the status line shows the session root, so an untagged cross-repo write looks local (commit `0ade33e`). Rule = 4.5 lines; rationale = 6.5 lines | rule yes; rationale no |
| 7 | Never hand-edit `repos.yml` (3) | it is a lockfile the verbs write | `bootstrap.sh` replays it; task genesis 018 found `setup.sh` itself told users to hand-edit it. Needed before the edit | yes |
| 8 | Never hand-write runtime files (3) | `summary.md`, `daily-plan-summary.md`, `state/` belong to the daily run | the next run overwrites a hand edit (DESIGN §7.3, runtime class) | yes |
| 9 | Machinery is overwritten (7) | list of machinery files; list of content files; README roster | an edit to machinery is lost on `update.sh` (DESIGN §7.3). The full table is in guide §6, so the content list and README detail repeat it | the machinery list, yes; the rest, no |
| 10 | Triage area (3) | `.workspace/project/tasks/` is for work with no repo home | stops child-repo work being filed in the wrapper (DESIGN §8.7, commit `3577ff7`). The vendored task-system skill does not know this rule | yes, 2 lines |
| 11 | `.git` is a FILE (2) | test `-e`, never `-d` | `-d` silently misses every worktree (DESIGN §7.6; dogfood 12 lines 46, 185). Needed before a script or test is written | yes |
| 12 | Version footer (2) | generator version; refresh with `update.sh` | test §6 "block carries a version echo"; test at line 382 checks that it follows a bump. "canonical version lives in config.yml": no evidence it helps the agent | yes, 1 line |
| — | Blank lines (7) | spacing | — | — |

| # | Rule lines vs rationale lines | Suggestion | Lines saved |
|---|---|---|---|
| 1 | all structure | keep | 0 |
| 2 | all rationale | shorten to 1 line that points at DESIGN §9 | 5 |
| 3 | 2 rule, 2 rationale | shorten (proposed lines 7–8) | 2 |
| 4 | all rule | shorten wording (proposed lines 10–12) | 1 |
| 5 | 3 rule, 2 rationale | shorten; keep the `guard.sh` reference (lines 14–16) | 2 |
| 6 | 4.5 rule, 6.5 rationale | shorten to the rule, the tag format, and a one-clause reason. Move the rationale to a new guide section, "Working across repos" (lines 17–21) | 6 |
| 7 | 2 rule, 1 pointer | shorten; name the verbs as "the repo verbs" (guide §3 lists them) | 1 |
| 8 | 2 rule, 1 rationale | shorten | 1 |
| 9 | 3 rule, 4 repeat of guide §6 | shorten to the machinery list plus "everything else is yours (guide §6)" | 4 |
| 10 | 2 rule, 1 wording | shorten | 1 |
| 11 | all rule | keep | 0 |
| 12 | 1 rule, 1 detail | shorten to 1 line | 1 |
| | | **total** | **24** |

Nothing is removed. Every rule stays. Only rationale, repeats, and the
maintainer note leave.

Notes:

- **Element 2:** I did not check whether Claude Code passes HTML comments in
  `CLAUDE.md` to the model. The test counts the comment's lines either way.
- **Element 6:** the task's option B noted that the rationale is "the part that
  persuades". The proposed text keeps one clause of it ("the status line shows
  the session root") in the kernel. The rest moves to the guide.
- **Element 9:** the proposal drops the explicit list of content files
  (`repos.yml`, `config.yml`, `daily-plans/`). Element 7 still covers
  `repos.yml`. Guide §6 holds the full list.
- **Tests:** every assertion that greps the block still matches the proposed
  text (§6 lines 310–319, version echo, 8k guide pointer and the
  no-routine-mechanics check). The task's 36.1 assertions are still to add.

### Part 2 — published guidance on file size

| Source | Guidance | Date |
|---|---|---|
| Anthropic, Claude Code memory docs — <https://code.claude.com/docs/en/memory> | "target under 200 lines per CLAUDE.md file. Longer files consume more context and reduce adherence." Imports "don't reduce its context cost". Move procedures to skills or path-scoped rules | not shown |
| Anthropic, Claude Code best practices — <https://code.claude.com/docs/en/best-practices> (the old `anthropic.com/engineering/claude-code-best-practices` URL redirects here) | "every line in it takes a little of Claude's attention on every task". Defers to the memory guide's 200 | not shown |
| Anthropic, "Effective context engineering for AI agents" — <https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents> | no number. "the smallest set of high-signal tokens"; "minimal does not necessarily mean short" | 2025-09-29 |
| HumanLayer, "Writing a good CLAUDE.md" — <https://www.humanlayer.dev/blog/writing-a-good-claude-md> | "< 300 lines is best, and shorter is even better"; their own root file is under 60 lines. Says models follow ~150–200 instructions, and the harness uses ~50 | 2025-11-25 |
| Philipp Schmid, "Writing a good AGENTS.md" — <https://www.philschmid.de/writing-good-agents> | "General consensus is <300 lines"; repeats HumanLayer's under-60 and 150–200 instructions | 2026-02-24 |
| vLLM contributor docs — <https://docs.vllm.ai/en/v0.23.0/contributing/editing-agent-instructions/> | "Keep `AGENTS.md` under 200 lines and each domain guide under 300 lines" | page footer 2026-03-25 |
| dev.to, "Your CLAUDE.md is too long" — <https://dev.to/davekurian/your-claudemd-is-too-long-the-200-line-ceiling-that-actually-works-1fb0> | under 200 lines; counts instructions, not lines | "Jun 5", year not shown |
| AI Hero, "A complete guide to AGENTS.md" — <https://www.aihero.dev/a-complete-guide-to-agents-md> | no number: "as small as possible" | updated 2026-01-18 (page metadata) |

Where the sources disagree or give no number:

- **200 or 300.** Anthropic and vLLM give 200 lines. HumanLayer and Schmid give
  300. Two sources give no number.
- **Anthropic's own figure.** HumanLayer (2025-11) says Anthropic has no
  official length recommendation. The current memory docs give 200 and show no
  date. The 200 may be newer than that post. I could not confirm when it was
  added.
- **Instructions, not lines.** The "150–200 instructions" figure comes from
  HumanLayer alone; the other sources repeat it. I found no study behind it.
- **No source gives a token number** for `CLAUDE.md`.
- **Every source sets the limit for the whole file.** None gives a figure for
  one section of a shared file, as the 60-line block cap does.

### Measurements

Tokens are estimates: bytes ÷ 4.

| File | Lines | Bytes | ~Tokens |
|---|---|---|---|
| generated `CLAUDE.md` (from `template/CLAUDE.md`) | 66 | 3,940 | ~1,000 |
| — of which the managed block | 60 | 3,640 | ~900 |
| `dev-workspace/CLAUDE.md` (the real file) | 185 | 10,107 | ~2,500 |
| — managed block | 60 | — | ~900 |
| — vendored task-system block | 15 | 832 | ~200 |
| — owner's leader rules (line 84 on) | 102 | 5,359 | ~1,350 |
| proposed block, with task 36's rule | 44 | 2,900 | ~730 |

A session rooted in `dev-workspace` also loads the global `~/.claude/CLAUDE.md`
(31 lines, ~700 tokens) and the auto-memory index.

### Comparison: is 60 lines strict, typical, or loose?

- **For the block, 60 is strict.** It is 30% of Anthropic's 200-line per-file
  figure. It equals HumanLayer's size for a *whole* root file.
- **For the whole file, the real file is near the ceiling.** `dev-workspace`
  is at 185 of 200. Option A (raise the cap, add 8 lines) takes it to ~193. The
  proposed block takes it to ~169.
- **A strict block cap fits a shared file.** The block is the part the owner
  cannot edit. A small block leaves room for the owner's own sections.
- **The cap counts lines, not tokens.** The second-brain note
  `agent-instruction-placement` says to measure tokens. Long lines and tables
  cost more than their line count shows. The test does not see that.
- **Duplication.** `dev-workspace` rule 8 covers the same ground as this task's
  rule. If 36.2 shrinks rule 8 to a pointer, the real file gets shorter overall.

### Proposed streamlined block (44 lines; 36 without task 36's rule)

Lines 22–29 are task 36's rule, verbatim from **Proposed kernel text**.

```markdown
<!-- git-workspace:begin — managed by create-git-workspace; do not edit inside this block -->

## Workspace machinery (managed)

<!-- KERNEL: only rules that would be too late if loaded on demand. See DESIGN.md §9. -->

This repo (`{{WORKSPACE_NAME}}`) is a **git-workspace**: a wrapper that manages a
*set* of repos and worktrees checked out beside it. Its machinery is in `.workspace/`.

**Full procedure:** the `workspace-status` skill, or
[`.workspace/status-guide.md`](.workspace/status-guide.md). Read it before you add or
remove a repo, set up or debug the scheduled routine, or run the status pipeline.

- **`cd` into the target child first.** Run every git/build command from inside it,
  never from the wrapper root, or you can stage a child into the wrapper (`guard.sh`).
  Do code work in the owning child, from a session rooted there.
- **Name the repo before you touch it.** Announce any command or file change outside
  the session's root first, tagged `[<workspace>/<repo>]`, in the message, not only
  the command. Use the same tag on the result (`✅ [dev-workspace/foo] abc1234 — title`)
  and on any question you stop to ask. The status line shows the session root, not
  where you `cd`'d; the guide's cross-repo section says why.
- **Reply format.** Name things so the reader can follow them across replies.
  1. Give each open topic a short bracketed name, e.g. `[dispatch]`. Keep it while the topic is open.
  2. Number items with the topic name: `dispatch-1`, `dispatch-2`. Never restart; a new item takes the next number.
  3. Name a task by a few-word title. Add its ID in parentheses only when the reader
     needs it to find the task. Never use a bare ID as the name of a thing.
  4. Commit SHAs appear only in the end-of-turn table, in its last column. Not in prose.
  5. The end-of-turn table's first column is the label, and each row has a short
     title. Each "Needs your attention" item starts with its label.
- **Never hand-edit `.workspace/repos.yml`.** It is a lockfile the repo verbs write
  and `bootstrap.sh` replays. `make` (no target) lists every verb.
- **Never hand-write `summary.md`, `daily-plan-summary.md`, or `.workspace/state/`.**
  The daily status run owns them and overwrites the day.
- **`update.sh` overwrites the machinery:** `.workspace/scripts/`, `prompts/`,
  `templates/`, `status-guide.md`, `.github/workflows/`, `.gitignore`, `Makefile`,
  this block, and the README roster block. Everything else is yours (guide §6).
- **`.workspace/project/tasks/` is the triage area** for work with no repo home.
  Work that belongs to an existing child goes in that child's task-system.
- **A worktree's `.git` is a FILE, not a directory.** Test `[ -e <path>/.git ]`,
  never `[ -d <path>/.git ]` — the `-d` form silently misses every worktree.

_Managed by create-git-workspace v{{GENERATOR_VERSION}}. Refresh with `update.sh`._

<!-- git-workspace:end -->
```

What moves where, if the owner applies this:

| From | To |
|---|---|
| maintainer comment (element 2) | DESIGN §9 (already says it); the block keeps a 1-line pointer |
| `.gitignore` allowlist detail (element 3) | guide §1 (already says it) |
| "Name the repo" rationale (element 6) | a new guide section, "Working across repos" (to write) |
| content-file list and README roster detail (element 9) | guide §6 (already says it) |
| "canonical version lives in config.yml" (element 12) | dropped; guide §1 layout lists `config.yml` |

Applying it touches `template/CLAUDE.md` and `template/workspace/status-guide.md`.
No test assertion breaks. DESIGN §9 needs no change if the cap stays 60.
