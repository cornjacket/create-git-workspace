# 32 — a child session must not load the instruction files above it

Status: **filed 2026-11-17**. The user approved the direction. Design details
below are open to change until the task starts.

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
`keep` entries, and prints absolute paths. The launch and the settings writer
both read its output. The generator does not know what sits above a workspace,
so the lister uses **no hardcoded paths**. Whichever of this task and `dispatch`
`002` starts first builds the lister. The other reuses it.

## This task: tabs the user opens directly

1. `add-repo.py` and `bootstrap.sh` write `claudeMdExcludes` into each child's
   `.claude/settings.local.json`. They merge the key and keep every other key
   in that file.
2. A refresh step rewrites the key when parent files change. Candidates:
   `update.sh`, or the daily run. See open question 2.
3. A check mode reports a child whose excludes are stale, and exits non-zero.
   Follow the `inject-kernel.py --check` precedent.

**Never write the key into a committed settings file.** The paths are specific
to one workspace on one machine. A shared child repo must stay
workspace-agnostic, the same rule `inject-kernel.py` follows for its text.

## Acceptance

- A child session contains no text from any parent instruction file. Test it
  with a marker phrase in each parent `CLAUDE.md`, `CLAUDE.local.md` and
  `.claude/rules/*.md`, as in the facts above.
- The child's own instructions and `~/.claude/CLAUDE.md` still load.
- A file on the `keep` list still reaches the child.
- `add-repo.py` and `bootstrap.sh` write the key into
  `.claude/settings.local.json` only. No tracked file in the child changes.
- Re-running either verb gives zero diff. Other keys in the file survive.
- After a parent file is added, the refresh step adds it to the excludes, and
  the check mode reported it as stale before the refresh.
- The suite covers the lister, the writer, `keep`, and the check mode against
  the `git-workspace-test` fixture.

## Open questions

1. **Is `~/.claude/` a parent?** A workspace under `~/src/` has `~` as an
   ancestor. The walk then finds `~/.claude/rules/*.md`, which are the user's
   global rules, not a parent project's. The rule keeps
   `~/.claude/CLAUDE.md`. The lister probably keeps the user's rules too, but
   that is not tested. Also unchecked: a `~/CLAUDE.md`, which is a parent in
   the plain sense.
2. **Which step refreshes the excludes?** `update.sh` runs only when the
   generator changes. The daily run is regular, but it runs remotely, where the
   local paths do not exist. A local verb, or a check in `make status`, may fit
   better.
3. **How does `keep` name a file?** Absolute paths break when the workspace
   moves. Paths relative to the workspace root cannot name a file above the
   root without `..`.
4. **Do `claudeMdExcludes` lists merge across settings files?** If a child
   commits its own `claudeMdExcludes` in `.claude/settings.json`, does the local
   file add to it or replace it? The same question applies to `--settings` in
   `dispatch` `002`.
5. **Does the leader session need the same rule?** The leader is rooted at the
   workspace root and loads any umbrella `CLAUDE.md` above it. Out of scope
   here; recorded so that it is a decision, not an omission.
