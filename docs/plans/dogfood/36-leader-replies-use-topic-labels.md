# 36 — a leader's replies name work by bare IDs and restart their lists

Status: **filed 2026-11-28**, **blocked on a decision**. The rule below is the
owner's (decided 2026-11-28). Its home is clear, but that home has no room. See
**Decision needed**.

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

## Decision needed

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

Do not answer these in this task. Move each one to **Decisions**, with the
reason, when the owner settles it.

1. **Must topic labels survive across sessions?** If yes, they need to live on
   disk, for example as a triage task's title. If no, a new session starts its
   labels again.
2. **Which option above?** See **Decision needed**.

## Subtasks

### 36.1 — the rule in the template

- Add the rule to the managed block in `template/CLAUDE.md`, under 15 lines.
- Add assertions to `tests/run-tests.sh` section 6, beside the "Name the repo"
  assertions: the block carries the rule's heading and the `dispatch-1` label
  form.
- The full suite passes, kernel-size check included.

### 36.2 — roll out (a later step, with the owner's approval)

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
