# 37 — the workspaces' task systems lag the child repos by two releases

Status: **built 2026-11-28, awaiting review**. The owner approved the bump on
2026-11-28. Roll-out to the real workspaces is the leader's step (see **Out of
scope**).

## The defect

Each workspace's own task system (`.workspace/project/tasks/`) comes from
`vendor/create-project-system/`. `setup.sh` installs it and `update.sh` upgrades
it. The vendored copy is `v0.1.0-2-gaa757cf`, vendored 2026-08-01.

The child repos were upgraded to `create-project-system` v0.3.0 on 2026-11-17.
So the workspaces run an older task system than their children:

- The workspaces' `task-config.sh` carries no version stamp. Nobody can tell
  which generator wrote it.
- An epic that predates a status folder never gains that folder. v0.3.0 adds
  `new-epic.sh --repair`, and `generate.sh` uses it to backfill.

## The fix

Re-vendor `generate.sh` and `src/` from the upstream `v0.3.0` tag.

- Use the tag, not the upstream working tree. The working tree is past v0.3.0.
  Export the tag with `git archive`, as the child-repo upgrade did.
- v0.3.0's `generate.sh` exits if `VERSION` is missing beside it. Vendor
  `VERSION` too.
- `tools/revendor.sh` copies only `generate.sh` and `src/`. Make it copy
  `VERSION`, or the next re-vendor breaks the generator.
- Update the pin in `vendor/README.md`: tag, SHA, date, what is copied.

## Steps

1. Re-vendor from the `v0.3.0` tag. Update `vendor/README.md`.
2. Check that the flags `lib/generator.sh` passes (`install_task_system`) still
   exist in v0.3.0. If a flag was renamed or removed, stop and report.
3. Run `./tests/run-tests.sh`. Update tests or goldens only where they pin the
   old vendored output.
4. Test the upgrade on a throwaway workspace stamped with the old vendor. Run
   `update.sh` over it. Show that task content is unchanged and only machinery
   changes, and that `GENERATOR_VERSION="0.3.0"` appears.

## Acceptance

- `vendor/create-project-system/` matches `git archive v0.3.0 generate.sh src VERSION`.
- `vendor/README.md` names `v0.3.0` and its SHA.
- The full suite passes.
- An `update.sh` run over an old-vendor workspace changes machinery only and
  stamps `GENERATOR_VERSION="0.3.0"`.

## Result (2026-11-28)

- `vendor/create-project-system/` now matches the `v0.3.0` tag
  (`a884734`) byte for byte, `VERSION` included. Eight files changed upstream
  since the old pin; the vendored copy had no local edits.
- The flags `install_task_system` passes (`--target-repo`, `--tasks-dir`,
  `--with-skill`, `--with-status`, `--inject-claude-md`) all exist in v0.3.0.
  The argument parser did not change.
- `tools/revendor.sh` now copies `VERSION`. `vendor/README.md` holds the new pin,
  a corrected flag list, and the `git archive` recipe for pinning a tag.
- `./tests/run-tests.sh`: 451 passed, 0 failed, 1 skipped; exit 0. No test or
  golden needed a change.
- Upgrade test: a throwaway workspace stamped by the old vendor, with two tasks
  and a hand edit. The new `update.sh` rewrote 6 machinery files under
  `scripts/` and `docs/`. `git diff` on the epic (`main/`) was empty. The
  generator printed `installed: unstamped`, and `task-config.sh` gained
  `GENERATOR_VERSION="0.3.0"`. A second run changed nothing more.

## Out of scope

- Running `update.sh` on any real workspace. The leader does that after the
  owner approves the push.
- The upstream `create-project-system` repo.

## Model

`create-ai-builder` made the same bump: task
`15d940-target-setup-uses-generator-for-tasks`, commit `a04c075`.
