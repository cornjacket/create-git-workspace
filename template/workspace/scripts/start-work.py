#!/usr/bin/env python3
"""Start a background child session on one task: on its own branch, or on main.

    start-work.py <repo> <task> --title TEXT (--prompt-file FILE | --prompt TEXT)
                  [--base REF | --main] [--keep PATH]...

The leader's work-start verb (`dispatch` 002, 013). It returns as soon as turn
1 is started; it does not wait for the child.

TWO MODES (decision 27, amending 26). BRANCH MODE IS THE DEFAULT; `--main`
opts in to on-main mode, for tiny edits.

  branch    The default. `main` only receives reviewed work, and an unwanted
            run costs a deleted branch, not a revert. `add-worktree.py <repo>
            work/<task> --run <id>`: a new branch, a worktree beside the
            parent at `<repo>-work-<task>`, and an entry in the machine-local
            list `.workspace/runs/worktrees.json` (decisions 18, 20). `--base`
            picks the commit the branch starts from. The main checkout stays
            on `main`. There is no `--branch` flag: the default needs none,
            and `--branch` is an unknown flag (`013`, the owner's follow-up).
  --main    The child runs in the repo's MAIN CHECKOUT, on its default branch
            (the entry's registered `branch`, default `main`). No worktree, no
            local-list entry. Refused, before anything is made, if:
              - another on-main run of the same repo is open (`ended_at`
                null), or a run folder that may be one cannot be read: at
                most one open on-main run per repo;
              - the main checkout is dirty, or not on its default branch.
            A branch-mode run of the same repo may be open at the same time:
            it works in its own worktree.

Both modes then make the same things:

  1. The run directory `.workspace/runs/<YYYY-MM-DD>-<repo>-<task>/`, with the
     prompt as `turns/1.prompt.md` (`001`).
  2. `settings.json`: the parent-instruction lister's `claudeMdExcludes`
     for the folder the child runs in (decisions 10 and 12), and
     `permissions.deny` rules against a push or a PR merge (decision 31; a
     guard, not a sandbox). No hooks: the turn script sets each turn's end
     state (decision 22).
  3. A new UUID, written into `status.json` as the session ID before turn 1
     starts (decision 15). `status.json` records the `mode`; its `worktree`
     is the folder the child runs in (the main checkout, on-main).
  4. `run-turn.py --run <id> --turn 1`, detached in its own session, so it
     outlives the shell that ran this command. The turn script records the
     turn's start and exit in `status.json`.

NO TRACKED WRAPPER FILE CHANGES (decision 20). Everything this verb makes is
machine-local. There is nothing to commit. On-main, the child commits on the
default branch in the main checkout; the push stays the owner's gate.

THE TITLE IS GIVEN, NOT LOOKED UP (decision 20, runs-2). Child repos use
different task systems, so the leader passes the task's title with `--title`.
It is written once (`011` gap 3).

THE LIMIT ON OPEN RUNS (`010`, decision 33). At most `run_max_open` runs
(config.yml, default 2) are open at once, across all repos. A run is open
until `make run-end` ends it, in any state: `running`, `waiting`,
`finished` or `stopped`. At the limit the launch refuses, lists the open
runs, and names `make run-end`. There is no queue and no override flag. The
check and the new record are made under the launch lock
(`_runs_lib.start_locked`), so two launches cannot both take the last place.

Refusals, all before anything is made: the open-run limit, a run directory that already exists,
`claude` not on PATH, a bad repo name or task ID, a missing prompt or title,
`--base` with `--main`, and the on-main refusals above.
add-worktree.py then refuses an unregistered repo or an existing branch.
"""
import argparse
import os
import shutil
import subprocess
import sys
import uuid
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
from _instructions_lib import InstructionsError, write_run_settings  # noqa: E402
from _status_lib import (WORKSPACE_ROOT, StatusError, checkout_refusal,  # noqa: E402
                         load_config, registered_checkout)

SCRIPTS = Path(__file__).resolve().parent
BRANCH_PREFIX = "work/"


def branch_for(task):
    """The run's branch: `work/<task>` (owner decision worktree-1)."""
    return f"{BRANCH_PREFIX}{task}"


def find_worktree(rid):
    """The local-list entry add-worktree made for run `rid`."""
    return next((w for w in R.read_worktrees() if w["run"] == rid), None)


class Refused(Exception):
    """The launch was refused before the run's status.json was written."""


def max_open():
    """`run_max_open` from config.yml, else its default (decision 33)."""
    try:
        cfg = load_config()
        return R.watch_settings(cfg, R.LIMIT_CONFIG)["run_max_open"]
    except (StatusError, R.RunStatusError, OSError) as e:
        raise Refused(f"{e}. Nothing was made.") from None


def check_open_limit(limit):
    """Refuse at the open-run limit (`010`, decision 33). Call under
    `start_locked`, before anything is made."""
    try:
        runs = R.open_runs()
    except (R.RunStatusError, OSError) as e:
        raise Refused(f"cannot count the open runs: {e}. Nothing was made.") from None
    if len(runs) < limit:
        return
    shown = "\n".join(f"  {rid}  {state}" for rid, state in runs)
    raise Refused(
        f"{len(runs)} runs are open, and run_max_open in config.yml is {limit}. "
        f"A run is open until it ends, in any state. The open runs:\n{shown}\n"
        "End one with `make run-end RUN=<id>` (merge it first if the owner "
        "asks), then start this one. Nothing was made.")


def make_worktree(a, rid):
    """Branch mode: add-worktree, then (worktree path, branch, entry name)."""
    branch = branch_for(a.task)
    cmd = [sys.executable, str(SCRIPTS / "add-worktree.py"), a.repo, branch, "--run", rid]
    if a.base:
        cmd += ["--base", a.base]
    r = subprocess.run(cmd, capture_output=True, text=True)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    if r.returncode != 0:
        raise Refused("add-worktree failed; no run was started.")
    try:
        entry = find_worktree(rid)
    except R.RunStatusError as e:
        entry, why = None, str(e)
    else:
        why = f"no entry for run {rid}"
    if entry is None:
        raise Refused(f"add-worktree succeeded but the local worktree list has {why}.")
    return (WORKSPACE_ROOT / entry["path"]).resolve(), branch, entry["name"]


def write_run(a, rdir, prompt, folder, branch, mode, cleanup_hint):
    """Write turns/1.prompt.md, settings.json and status.json; return the session ID."""
    try:
        R.write_atomic(rdir, R.prompt_file(1), prompt)
        write_run_settings(rdir, folder, keep=a.keep)
        session_id = str(uuid.uuid4())
        R.write_status(rdir, R.new_status(
            repo=a.repo, task=a.task, title=a.title.strip(), worktree=str(folder),
            branch=branch, session_id=session_id, mode=mode))
    except (R.RunStatusError, InstructionsError, OSError) as e:
        sys.exit(f"start-work: cannot write the run directory {rdir}: {e}\n{cleanup_hint}")
    return session_id


def start_branch(a, rid, rdir, prompt, limit):
    """Branch mode: the limit check, the worktree and the record, under the
    launch lock (decision 33). An unknown repo is refused before the lock,
    so a refusal makes no `.workspace/runs/` folder."""
    try:
        registered_checkout(a.repo)
    except StatusError as e:
        raise Refused(f"{e}. Nothing was made.") from None
    with R.start_locked():
        check_open_limit(limit)
        folder, branch, entry_name = make_worktree(a, rid)
        session_id = write_run(
            a, rdir, prompt, folder, branch, R.MODE_BRANCH,
            f"The worktree stays. Remove it with: "
            f"make remove-worktree ARGS=\"{entry_name}\"")
    return folder, branch, session_id


def start_on_main(a, rid, rdir, prompt, limit):
    """On-main mode: checks and the record under the launch lock (decision 26)."""
    try:
        folder, branch = registered_checkout(a.repo)
    except StatusError as e:
        raise Refused(f"{e}. Nothing was made.") from None
    why = checkout_refusal(folder, branch)
    if why:
        raise Refused(f"{why}. An on-main run needs a clean main checkout on its "
                      "default branch. Nothing was made.")
    folder = folder.resolve()
    with R.start_locked():
        check_open_limit(limit)
        try:
            hits, unreadable = R.open_main_runs(a.repo)
        except R.RunStatusError as e:
            raise Refused(f"{e}. Nothing was made.") from None
        if hits:
            raise Refused(
                f"run {hits[0]} is an open on-main run of {a.repo}. At most one "
                "on-main run per repo is open at a time (decision 26). End it "
                f"with `make run-end RUN={hits[0]}`, or start this one "
                "without --main. Nothing was made.")
        if unreadable:
            raise Refused(
                f"the run folder {unreadable[0]} has an unreadable status.json, so "
                f"it may be an open on-main run of {a.repo}. Fix or remove it "
                "first. Nothing was made.")
        if rdir.exists():
            raise Refused(f"run directory {rdir} already exists. One run per repo, "
                          "task and day.")
        session_id = write_run(a, rdir, prompt, folder, branch, R.MODE_MAIN,
                               f"Remove {rdir} before you try again.")
    return folder, branch, session_id


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("repo", help="a registered `type: standard` repo")
    ap.add_argument("task", help="the task ID in that repo's task system")
    ap.add_argument("--title", required=True, help="the task's title, written once")
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--prompt-file", metavar="FILE", help="turn 1's prompt (the brief)")
    src.add_argument("--prompt", metavar="TEXT", help="turn 1's prompt, inline")
    ap.add_argument("--main", action="store_true",
                    help="run in the repo's main checkout, on its default branch, "
                         "for tiny edits (default: a new work/<task> branch in its "
                         "own worktree)")
    ap.add_argument("--base", metavar="REF", help="the commit the branch starts from "
                                                  "(default: the parent's branch); "
                                                  "not with --main")
    ap.add_argument("--keep", action="append", default=[], metavar="PATH",
                    help="an absolute parent instruction file the child still loads")
    a = ap.parse_args(argv)

    # --- refusals, before anything is made ---
    try:
        rid = R.run_id(a.repo, a.task)
        rdir = R.run_dir(rid)
    except R.RunStatusError as e:
        sys.exit(f"start-work: {e}")
    if a.base and a.main:
        sys.exit("start-work: --base cannot go with --main. An on-main run works "
                 "on the default branch as it is. Nothing was made.")
    if rdir.exists():
        sys.exit(f"start-work: run directory {rdir} already exists. "
                 "One run per repo, task and day.")
    if shutil.which("claude") is None:
        sys.exit("start-work: `claude` is not on PATH. Nothing was made.")
    if a.prompt_file:
        try:
            prompt = Path(a.prompt_file).read_text()
        except OSError as e:
            sys.exit(f"start-work: cannot read the prompt file: {e}")
    else:
        prompt = a.prompt
    if not prompt.strip():
        sys.exit("start-work: the prompt is empty. Nothing was made.")
    if not a.title.strip():
        sys.exit("start-work: the title is empty. Nothing was made.")

    # --- the folder the child runs in, and the record ---
    try:
        limit = max_open()
        if not a.main:
            folder, branch, session_id = start_branch(a, rid, rdir, prompt, limit)
        else:
            folder, branch, session_id = start_on_main(a, rid, rdir, prompt, limit)
    except Refused as e:
        sys.exit(f"start-work: {e}")

    # --- turn 1, in the background ---
    try:
        driver = R.spawn_turn(rid, rdir, 1)
    except OSError as e:
        R.turn_exited(rdir, 1, 127, False)
        sys.exit(f"start-work: cannot start the turn script: {e}. The run is stopped.")

    name = R.child_name(a.repo, a.task)
    mode = "on-main" if a.main else "branch"
    print()
    print(f"[start-work] started turn 1 of run {rid} ({mode})")
    print(f"  run directory  {rdir}")
    if not a.main:
        print(f"  worktree       {folder}  (branch {branch})")
    else:
        print(f"  main checkout  {folder}  (branch {branch}; no worktree)")
    print(f"  session        {name}  {session_id}")
    print(f"  turn script    PID {driver}; the claude PID goes into status.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
