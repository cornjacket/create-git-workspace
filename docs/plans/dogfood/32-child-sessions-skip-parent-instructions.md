# 32 — a child session must not load the instruction files above it

Status: **filed 2026-11-17**. **Driven by [`dispatch`](../dispatch/PLAN.md)
from 2026-11-17** (`dispatch` decision 11), on the same terms as `12` and `25`:
the file stays here. The user approved the direction; see **Decisions** for
what is settled.

## The defect

Claude Code loads every `CLAUDE.md` from the working directory up to `/`. It
does not stop at a git root. A child repo in a workspace therefore loads the
wrapper's `CLAUDE.md`, and any umbrella `CLAUDE.md` above the wrapper. The
wrapper's rules are written for the leader, not for a child. A child that obeys
them can act on its siblings or on the wrapper.

`dev-workspace` uses an interim rule for this (its `CLAUDE.md`, rule 2, commit
`5ec18c6`). This task makes the generator do it for every workspace.

## Verified facts

Tested 2026-11-17 with `claude -p` sessions, using a marker phrase in each
parent file.

1. Claude Code loads every `CLAUDE.md` from the working directory up to `/`.
   It does not stop at a git root.
2. A parent's `CLAUDE.local.md` and `.claude/rules/*.md` also reach a nested
   child.
3. The `claudeMdExcludes` setting blocks all three file types. It works from
   the child's `.claude/settings.json`. It also works from
   `claude -p --settings '{"claudeMdExcludes":[...absolute paths...]}'`, with no
   file in the child.
4. A resumed session (`claude -p -r <id>`) without `--settings` loads the
   excluded files again. Every resume must pass the same settings.
5. A session started through a symlink uses the physical path, so a symlinked
   layout also isolates a child. But plain `find` and `rg` then skip symlinked
   children. **Do not use that layout.**

Tested 2026-11-17 by the leader, on Claude Code 2.1.327:

6. `claudeMdExcludes` lists **merge**. A child whose own `.claude/settings.json`
   excludes file A, launched with `--settings` excluding file B, loaded neither
   A nor B. The `--settings` list adds to the child's list.
7. **Reverse bleed.** A session rooted at a workspace that reads a file in a
   child loads that child's `CLAUDE.md` into the leader's context.
   `claudeMdExcludes` with the glob `<workspace>/*/CLAUDE.md` stopped it, and
   the workspace's own `CLAUDE.md` still loaded. Not tested: deeper child files
   (`<child>/sub/CLAUDE.md`), a child's `CLAUDE.local.md`, and a child's
   `.claude/rules/`.
8. `--bg` and `attach` were not tested. `claude --bg` refused to start in a
   folder with no accepted trust prompt. See `dispatch` open question 8.

## The rule

A child session loads only two sets of instructions:

- the child's own files;
- the user's global `~/.claude/CLAUDE.md`.

Every other instruction file between the child and `/` is excluded. Default:
exclude all. A `keep` list in the workspace's `config.yml` names parent files
that must still reach children.

## Two entry points, one lister

A child session starts in two ways. Both need the same exclusion list.

| Entry point | Who starts it | Where the exclusion goes | Owner |
|---|---|---|---|
| Leader launch (work start, hand-over) | the leader | `--settings` on the launch and on every resume | `dispatch` `002`, `proposals` `004` |
| A tab the user opens in a child | the user | the child's untracked `.claude/settings.local.json` | **this task** |

**One lister, not two.** A script walks from a child to `/`. It lists every
`CLAUDE.md`, `CLAUDE.local.md` and `.claude/rules/*.md` it finds, removes the
`keep` entries, and prints absolute paths. It never lists the user's global
files, `~/.claude/CLAUDE.md` and `~/.claude/rules/*.md` (decision 1). The launch and the settings writer
both read its output. The generator does not know what sits above a workspace,
so the lister uses **no hardcoded paths**. Whichever of this task and `dispatch`
`002` starts first builds the lister. The other reuses it.

## This task: tabs the user opens directly

1. `add-repo.py` and `bootstrap.sh` write `claudeMdExcludes` into each child's
   `.claude/settings.local.json`. They merge the key and keep every other key
   in that file.
2. A local refresh step rewrites the key in every child, so it follows parent
   files that were added or removed. Proposed home: the morning ff-only pull
   (`pull.sh`, `make pull`). The remote daily run does not do it (decision 2).
3. A check mode reports a child whose excludes are stale, and exits non-zero.
   Follow the `inject-kernel.py --check` precedent.

**Never write the key into a committed settings file.** The paths are specific
to one workspace on one machine. A shared child repo must stay
workspace-agnostic, the same rule `inject-kernel.py` follows for its text.

## Acceptance

- A child session contains no text from any parent instruction file. Test it
  with a marker phrase in each parent `CLAUDE.md`, `CLAUDE.local.md` and
  `.claude/rules/*.md`, as in the facts above.
- The child's own instructions, `~/.claude/CLAUDE.md` and `~/.claude/rules/*.md`
  still load. The lister never lists them, even when `~` is an ancestor.
- A file on the `keep` list still reaches the child.
- `add-repo.py` and `bootstrap.sh` write the key into
  `.claude/settings.local.json` only. No tracked file in the child changes.
- Re-running either verb gives zero diff. Other keys in the file survive.
- After a parent file is added, the check mode reports the child as stale, and
  the morning pull's refresh adds the file to the excludes.
- The suite covers the lister, the writer, `keep`, and the check mode against
  the `git-workspace-test` fixture.

## Decisions

Settled by the user on 2026-11-17.

1. **The lister stops before the user's global files.** `~/.claude/CLAUDE.md`
   and `~/.claude/rules/*.md` are the user's global rules, not workspace rules,
   so they always reach a child. This holds when `~` is an ancestor of the
   workspace, which is the normal case under `~/src/`. (Was open question 1.)
2. **Two refresh paths.** (a) Leader launches compute the exclude list at
   launch time, so they never go stale (`dispatch` decision 12). (b) For tabs
   the user opens directly, a local step rewrites each child's
   `.claude/settings.local.json`. The proposed home is the morning ff-only pull;
   a better local step can still replace it. The remote daily run does not do
   it: the local paths do not exist there. (Was open question 2.)

## Open questions

Move each to **Decisions** once resolved, rather than deleting it.

1. ~~Is `~/.claude/` a parent?~~ **Settled** — decision 1. Still unchecked: a
   `~/CLAUDE.md`, which is a parent in the plain sense and is excluded by
   default.
2. ~~Which step refreshes the excludes?~~ **Settled** — decision 2. Still open:
   whether a local step better than the morning pull exists. `pull.sh` runs
   unattended and its contract is "advance cleanly, or stop". Check that a
   settings rewrite fits that contract, and that it runs when the pull declines.
3. **How does `keep` name a file?** Absolute paths break when the workspace
   moves. Paths relative to the workspace root cannot name a file above the
   root without `..`.
4. **Do `claudeMdExcludes` lists merge across settings files?** **Partly
   answered** by fact 6: a `--settings` list adds to a child's committed
   `.claude/settings.json` list, so `dispatch` `002` is safe on this point.
   Still untested: whether `.claude/settings.local.json`, which this task
   writes, also adds to `.claude/settings.json` rather than replacing it.
5. **Does the leader session need the same rule?** The leader is rooted at the
   workspace root and loads any umbrella `CLAUDE.md` above it. Out of scope
   here; recorded so that it is a decision, not an omission.
6. **Should this task also write leader-side excludes?** Fact 7: the leader
   loads a child's `CLAUDE.md` when it reads a file in that child. One option:
   write `<workspace>/*/CLAUDE.md` into the workspace's own untracked
   `.claude/settings.local.json`. **The user has not decided.** If yes, also
   test the deeper child files fact 7 left out. Related to question 5, which
   covers the files *above* the leader rather than below it.
