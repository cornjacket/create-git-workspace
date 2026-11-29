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

Two workspaces use interim rules for this, written by hand:
`dev-workspace` (its `CLAUDE.md`, rule 2, commit `5ec18c6`) and
`personal-workspace` (commit `3b22242`). Both also carry the leader-side
excludes from decision 3. This task makes the generator do it for every
workspace.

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
8. `claude --bg` refused to start in a folder with no accepted trust prompt.
   Work start no longer uses `--bg` (`dispatch` decision 13), so `attach` does
   not matter here.

Tested 2026-11-17 by the leader, on 2.1.327. Fixture: workspace `ws`, child
repo `ws/child`, worktree `ws/child-wt` of that child, an umbrella file above
`ws`.

9. **Control.** A leader session with no excludes read `child/f.txt`,
   `child/sub/f.txt` and `child-wt/sub/f.txt`. It loaded the umbrella file, the
   child's `CLAUDE.md`, the deeper `child/sub/CLAUDE.md`, the child's
   `CLAUDE.local.md`, and the child's `.claude/rules/r.md`.
10. **One-level patterns miss deeper files.** With `<ws>/*/CLAUDE.md`,
    `<ws>/*/CLAUDE.local.md`, `<ws>/*/.claude/rules/**` and the umbrella path,
    everything was blocked except the deeper `child/sub/CLAUDE.md`.
11. **A deep glob blocks them.** With `<ws>/*/**/CLAUDE.md` in place of
    `<ws>/*/CLAUDE.md`, everything was blocked, including the deeper file. The
    workspace's own `CLAUDE.md` still loaded.
12. **Local and project settings merge.** In a child, a committed
    `.claude/settings.json` excluding A plus an untracked
    `.claude/settings.local.json` excluding B loaded neither A nor B.
13. **Worktrees inherit the main checkout's local settings.** A new worktree
    has no untracked files, so it has no `CLAUDE.local.md` and no
    `.claude/settings.local.json`. A session in the worktree still applied the
    **main checkout's** `.claude/settings.local.json` excludes: removing that
    file made the excluded umbrella file load in the worktree again. The
    session did not load the main checkout's `CLAUDE.local.md`.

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
| The leader session at the workspace root | the user | the workspace root's untracked `.claude/settings.local.json` | **this task** (decision 3) |

**One lister, not two.** A script walks from a child to `/`. It lists every
`CLAUDE.md`, `CLAUDE.local.md` and `.claude/rules/*.md` it finds, removes the
`keep` entries, and prints absolute paths. It never lists the user's global
files, `~/.claude/CLAUDE.md` and `~/.claude/rules/*.md` (decision 1). The launch and the settings writer
both read its output. The generator does not know what sits above a workspace,
so the lister uses **no hardcoded paths**. Whichever of this task and `dispatch`
`002` starts first builds the lister. The other reuses it.

**The lister is built** (2026-11-28, through `dispatch` `002` step 3; suite
section `8s`). It is `parent_instruction_files` in
`template/workspace/scripts/_instructions_lib.py`, with the CLI
`parent-instructions.py list <dir> [--keep PATH]...`. This task's writers
(steps 1-4 below) reuse it; none of them is built yet. Details:

- It lists `.claude/rules/**/*.md`, so subfolders of `rules/` count.
- It resolves the start directory to its physical path (fact 5).
- It finds `~` through `$HOME`. At `~` it skips `.claude/rules/`, and it
  never looks at `<dir>/.claude/CLAUDE.md`, so the global files never appear.
  `~/CLAUDE.md` is listed (open question 1's note).
- `keep` arrives as absolute paths. How `config.yml` names an entry is still
  open question 3, so nothing reads `config.yml` yet.

## This task: tabs the user opens directly, and the leader

1. `add-repo.py` and `bootstrap.sh` write `claudeMdExcludes` into each child's
   `.claude/settings.local.json`. They merge the key and keep every other key
   in that file.
2. The generator writes leader-side excludes into the workspace root's
   untracked `.claude/settings.local.json`, so every generated workspace gets
   them (decision 3). Same merge rule: the file often holds permissions, so
   never drop another key.
3. A **separate local refresh step** rewrites the key in every child and in the
   workspace root, so it follows parent files that were added or removed. It is
   not part of the morning pull: a diverged branch must not stop it. The remote
   daily run does not do it (decision 2).
4. A check mode reports a child or workspace root whose excludes are stale,
   and exits non-zero.
   Follow the `inject-kernel.py --check` precedent.

**Worktrees need no writer of their own** (fact 13). A session in a child's
worktree applies the main checkout's `.claude/settings.local.json`, so the
per-child writer covers that child's worktrees too, as long as the main
checkout's file exists. Leader launches still pass `--settings`, because they
must not depend on that file. A worktree placed directly under the workspace
root is also covered on the leader side by the `<ws>/*/**/CLAUDE.md` pattern.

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
- A session in a worktree of a child gets no parent text, through the main
  checkout's `settings.local.json` alone (fact 13).
- After a parent file is added, the check mode reports the child as stale, and
  the refresh step adds the file to the excludes. The refresh runs, and
  succeeds, on a workspace whose branch has diverged.
- A leader session that reads a file in a child loads only
  `~/.claude/CLAUDE.md` (and the user's global rules) and the workspace's own
  `CLAUDE.md`. The suite covers each child-side pattern against a real file:
  `CLAUDE.md` at the child root and deeper (`child/sub/CLAUDE.md`),
  `CLAUDE.local.md`, and `.claude/rules/`. The leader tested all of them by
  hand on 2026-11-17 (facts 9-11).
- Writing leader-side excludes into a workspace `settings.local.json` that
  already holds permissions keeps every permission byte-identical.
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
   `.claude/settings.local.json`. It is its own step, independent of the
   morning pull, so a diverged branch does not stop it (user, 2026-11-17,
   replacing the earlier proposal to put it in the pull). The remote daily run
   does not do it: the local paths do not exist there. (Was open question 2.)
3. **This task also writes leader-side excludes.** The generator merges
   `claudeMdExcludes` into the workspace root's untracked
   `.claude/settings.local.json`, keeping every other key. The list has two
   parts: the parent files above the workspace, from **the same lister** as the
   child side (no fixed paths), and the child-side patterns
   `<ws>/*/**/CLAUDE.md`, `<ws>/*/CLAUDE.local.md` and
   `<ws>/*/.claude/rules/**`. The first pattern is `*/**/`, not `*/`, so it
   also blocks deeper files such as `child/sub/CLAUDE.md` (facts 10-11; user,
   2026-11-17). Interim reference: `dev-workspace` and `personal-workspace` use
   exactly this shape by hand, with the umbrella `CLAUDE.md` as the one parent
   entry. (Was open questions 5, 6 and 7.)

## Open questions

Move each to **Decisions** once resolved, rather than deleting it.

1. ~~Is `~/.claude/` a parent?~~ **Settled** — decision 1. Still unchecked: a
   `~/CLAUDE.md`, which is a parent in the plain sense and is excluded by
   default.
2. ~~Which step refreshes the excludes?~~ **Settled** — decision 2: its own
   local step, not the morning pull.
3. **How does `keep` name a file?** Absolute paths break when the workspace
   moves. Paths relative to the workspace root cannot name a file above the
   root without `..`.
4. ~~Do `claudeMdExcludes` lists merge across settings files?~~ **Answered
   by facts 6 and 12:** a `--settings` list and a `settings.local.json` list
   both add to a child's committed `settings.json` list.
5. ~~Does the leader session need the same rule?~~ **Settled** — decision 3:
   the leader-side list includes the parent files above the workspace.
6. ~~Should this task also write leader-side excludes?~~ **Settled** —
   decision 3: yes.
7. ~~Do deeper child files reach the leader?~~ **Answered by facts 9-11:**
   yes, and `<ws>/*/**/CLAUDE.md` blocks them (decision 3). The
   `CLAUDE.local.md` and `.claude/rules/**` patterns also work against real
   files. Not tested: a `CLAUDE.local.md` or `.claude/rules/` **below** a
   child's root. The one-level patterns would miss them.
