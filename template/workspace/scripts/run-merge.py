#!/usr/bin/env python3
"""Fast-forward the main checkout to a branch run's branch (`dispatch` 013, decision 25).

    run-merge.py <run-id>                make run-merge RUN=<id>

THE LEADER RUNS THIS ONLY WHEN THE OWNER ASKS, the same as a push
(decision 25). An unattended agent never lands work in `main` on its own.

For BRANCH-MODE runs only. An on-main run (decision 26) already works on the
default branch, so it has nothing to merge.

Under the run's lock (`_runs_lib.run_locked`, the lock a reply and the end
take), it refuses, with a non-zero exit and nothing changed, if:

  - the run has no directory or no valid status.json, or has ended;
  - the run is on-main;
  - the state is `running` (a MISMATCH too), or anything other than
    `finished`: the child has not reported `done`;
  - the run's worktree is not in the local list, is gone, or is dirty;
  - the main checkout is dirty, or not on its default branch (the entry's
    registered `branch`, default `main`);
  - an on-main run of the same repo is `running`: its child is working in
    that checkout now;
  - the merge is not a fast-forward: the default branch has commits the run
    branch does not.

Then it runs `git merge --ff-only work/<task>` in the main checkout.

It NEVER rebases, never resolves a conflict, never makes a merge commit, and
never pushes. A merge that is not a fast-forward goes back to the owner. It
does not end the run: the leader runs `make run-end` next, which removes the
worktree and keeps the branch.
"""
import argparse
import os
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
from _status_lib import (WORKSPACE_ROOT, StatusError, checkout_refusal,  # noqa: E402
                         git, registered_checkout)


class Refused(Exception):
    """The merge was refused; nothing was changed."""


def busy_main_runs(repo, runs_dir=None):
    """Open on-main runs of `repo` whose state is `running`."""
    hits, _ = R.open_main_runs(repo, runs_dir)
    out = []
    for rid in hits:
        try:
            if R.state_of(R.read_status(R.run_dir(rid, runs_dir))) == R.RUNNING:
                out.append(rid)
        except (R.RunStatusError, OSError):
            out.append(rid)
    return out


def merge(rid, runs_dir=None):
    """Fast-forward run `rid`'s branch into the main checkout.

    Returns (main checkout, default branch, run branch, old head, new head)."""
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
            raise Refused(f"run {rid} has ended. Merge its kept branch by hand, "
                          "if the owner wants it")
        if R.is_on_main(status):
            raise Refused(f"run {rid} ran on main: it has no branch to merge")
        state = R.state_of(status)
        if state == R.RUNNING:
            raise Refused(
                f"run {rid} is running (turn {R.turn_of(status)}). Wait for the "
                "turn to end. If `make runs` shows a MISMATCH, clear it first "
                f"with `make run-stop RUN={rid}`")
        if state != R.FINISHED:
            raise Refused(f"run {rid} is {state}, not finished: the child has not "
                          "reported `done`")
        branch = R.branch_of(status)
        repo = R.list_fields(status)["repo"]

        try:
            entries = R.worktrees_of_run(rid, runs_dir)
        except R.RunStatusError as e:
            raise Refused(f"cannot read the local worktree list: {e}") from None
        if len(entries) != 1:
            raise Refused(f"{len(entries)} listed worktrees name run {rid}; "
                          "expected one")
        wt = WORKSPACE_ROOT / entries[0]["path"]
        if not wt.is_dir():
            raise Refused(f"the run's worktree {wt} is gone")
        porcelain = git(["status", "--porcelain"], cwd=wt, check=False)
        if porcelain.returncode != 0 or porcelain.stdout.strip():
            raise Refused(f"the run's worktree {wt} is dirty: the child left "
                          "uncommitted or untracked files")

        try:
            main_dir, default = registered_checkout(repo)
        except StatusError as e:
            raise Refused(str(e)) from None
        why = checkout_refusal(main_dir, default)
        if why:
            raise Refused(why)
        try:
            busy = busy_main_runs(repo, runs_dir)
        except R.RunStatusError as e:
            raise Refused(str(e)) from None
        if busy:
            raise Refused(f"on-main run {busy[0]} of {repo} is running in the main "
                          "checkout. Wait for its turn to end")

        if git(["rev-parse", "--verify", "-q", f"refs/heads/{branch}"],
               cwd=main_dir, check=False).returncode != 0:
            raise Refused(f"branch {branch} does not exist in {main_dir}")
        if git(["merge-base", "--is-ancestor", default, branch],
               cwd=main_dir, check=False).returncode != 0:
            raise Refused(
                f"{branch} is not a fast-forward of {default}: {default} has "
                f"commits that {branch} does not. This verb never rebases or "
                "makes a merge commit. Ask the owner how to bring them together")

        old = git(["rev-parse", "HEAD"], cwd=main_dir, check=False).stdout.strip()
        r = git(["merge", "--ff-only", branch], cwd=main_dir, check=False)
        if r.returncode != 0:
            raise Refused(f"`git merge --ff-only {branch}` failed in {main_dir}: "
                          f"{(r.stderr or r.stdout).strip()}")
        new = git(["rev-parse", "HEAD"], cwd=main_dir, check=False).stdout.strip()
    return main_dir, default, branch, old, new


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("run", metavar="RUN_ID")
    a = ap.parse_args(argv)
    try:
        main_dir, default, branch, old, new = merge(a.run)
    except Refused as e:
        print(f"run-merge: refused: {e}. Nothing was changed.", file=sys.stderr)
        return 1
    if old == new:
        print(f"[run-merge] {default} in {main_dir} already holds {branch}; "
              "nothing to merge")
    else:
        print(f"[run-merge] fast-forwarded {default} in {main_dir}: "
              f"{old[:7]}..{new[:7]} ({branch})")
    print(f"[run-merge] not pushed: push {default} only when the owner asks")
    print(f"[run-merge] end the run with: make run-end RUN={a.run}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
