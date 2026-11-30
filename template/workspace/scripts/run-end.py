#!/usr/bin/env python3
"""End a work-start run (`dispatch` 005 and 013, decisions 24 and 26).

    run-end.py <run-id>                 make run-end RUN=<id>

What it does, under the run's lock (`_runs_lib.run_locked`, the lock a reply
takes), so no reply can start a turn halfway through:

  1. Refuses, with a non-zero exit and nothing changed, if:
       - the run has no directory or no valid status.json;
       - the state is `running`. A MISMATCH (`running`, no live process) is
         refused too: clear it with `make run-stop` first;
       - the run's worktree is still on disk but not in the local list, so
         this verb cannot remove it through `remove-worktree`.
  2. An ON-MAIN run (decision 26) has no worktree: nothing is removed, and
     the main checkout is left as it is. A BRANCH run's worktree is removed
     through `remove-worktree.py` (decision 18).
     That verb refuses a dirty worktree, keeps the branch, and does not check
     for a merge (decision 19, worktree-3). If it refuses, the run is not
     marked ended.
  3. Sets `ended_at` in status.json. The state is left as it was: it still
     says how the last turn ended. `ended` is a field, not a state (`011`
     gap 1 fixes the state names).

THE RUN FOLDER IS KEPT (decision 24): the turn prompts and replies are the only
record of what each turn was told and answered. `make runs` hides it unless
`ARGS=--all`; `make runs-clean` deletes it after the retention period.

THIS VERB NEVER MERGES OR PUSHES. It runs no git command of its own. A branch
run's branch is kept: the leader merges it with `make run-merge` before this
verb, and only when the owner asks (decision 25), or the owner merges or
deletes it.

A run that has already ended is reported and left as it is (exit 0). A run
whose worktree is already gone and unlisted is marked ended with nothing to
remove, so a second try after a failed write finishes the job.

Changes no tracked wrapper file (decision 20): the worktree, its local entry
and the run folder are all machine-local.
"""
import argparse
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402

REMOVE_WORKTREE = Path(__file__).resolve().parent / "remove-worktree.py"


class Refused(Exception):
    """The end was refused; nothing was changed."""


def end(rid, runs_dir=None):
    """End run `rid`. Returns (status, removed entry name or None, already)."""
    try:
        rdir = R.run_dir(rid, runs_dir)
    except R.RunStatusError as e:
        raise Refused(str(e)) from None
    if not rdir.is_dir():
        raise Refused(f"no run {rid!r} (no directory {rdir})")
    with R.run_locked(rdir):
        try:
            status = R.read_status(rdir)
        except FileNotFoundError:
            raise Refused(f"run {rid} has no {R.STATUS_FILE}") from None
        except (R.RunStatusError, OSError) as e:
            raise Refused(str(e)) from None
        if R.is_ended(status):
            return status, None, True
        if R.state_of(status) == R.RUNNING:
            raise Refused(
                f"run {rid} is running (turn {R.turn_of(status)}). Wait for the "
                "turn to end. If `make runs` shows a MISMATCH, clear it first "
                f"with `make run-stop RUN={rid}`")
        if R.is_on_main(status):
            return R.mark_ended(rdir), None, False
        try:
            entries = R.worktrees_of_run(rid, runs_dir)
        except R.RunStatusError as e:
            raise Refused(f"cannot read the local worktree list: {e}") from None
        if len(entries) > 1:
            raise Refused(f"{len(entries)} listed worktrees name run {rid}: "
                          f"{', '.join(e['name'] for e in entries)}. Remove the "
                          "extra ones with `make remove-worktree` first")
        removed = None
        if entries:
            removed = entries[0]["name"]
            r = subprocess.run([sys.executable, str(REMOVE_WORKTREE), removed],
                               capture_output=True, text=True)
            sys.stdout.write(r.stdout)
            if r.returncode != 0:
                sys.stderr.write(r.stderr)
                raise Refused(f"`remove-worktree {removed}` refused (exit "
                              f"{r.returncode}); the run is not marked ended")
        else:
            worktree = R.turn_launch(status)[0]
            if Path(worktree).exists():
                raise Refused(
                    f"the run's worktree {worktree} is still on disk but is not "
                    "in the local worktree list, so this verb cannot remove it. "
                    "Remove it by hand, then re-run")
        status = R.mark_ended(rdir)
    return status, removed, False


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("run", metavar="RUN_ID")
    a = ap.parse_args(argv)
    try:
        status, removed, already = end(a.run)
    except Refused as e:
        print(f"run-end: refused: {e}. Nothing was changed.", file=sys.stderr)
        return 1
    if already:
        print(f"[run-end] run {a.run} already ended at "
              f"{R.ended_at_of(status).isoformat()}; nothing to do")
        return 0
    on_main = R.is_on_main(status)
    if on_main:
        print(f"[run-end] run {a.run} ran on main: no worktree to remove; the main "
              "checkout is left as it is")
    elif removed is None:
        print(f"[run-end] run {a.run} had no worktree left to remove")
    print(f"[run-end] run {a.run} ended; state stays {R.state_of(status)}")
    if not on_main:
        print(f"[run-end] kept branch {R.branch_of(status)}: merge it (`make run-merge` "
              "before the end, when the owner asks) or delete it")
    print(f"[run-end] kept the run folder {R.run_dir(a.run)}; "
          "`make runs ARGS=--all` lists it, `make runs-clean` removes it later")
    return 0


if __name__ == "__main__":
    sys.exit(main())
