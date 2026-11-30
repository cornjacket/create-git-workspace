#!/usr/bin/env python3
"""Remove a work-start worktree and its entry in the local list. The branch stays.

    remove-worktree.py <name>

The end-of-run half of `add-worktree.py` (`dispatch` decision 18):

  1. Refuses a dirty worktree: uncommitted changes or untracked files.
  2. `git worktree remove <path>`, run from the parent repo, never `--force`.
  3. Drops the entry from the MACHINE-LOCAL list `.workspace/runs/worktrees.json`
     (`_runs_lib.remove_worktree`). No tracked wrapper file changes
     (decision 20).

It handles only entries in that list. A `type: worktree` entry in `repos.yml`
(the long-lived layout of `dogfood` `12`) is committed membership: remove it with
`delete-repo`.

THE BRANCH IS KEPT. Its commits live in the parent repo, not in the worktree
folder, so removing the folder loses nothing that was committed. The user
reviews, merges, and deletes the branch. That is why this verb refuses only on
dirt, and not on an unpushed branch the way `delete-repo.py` does.

The worktree goes first and the entry second. If git refuses the removal, the
entry stays, so the workspace still sees the worktree.

A worktree whose folder is already gone loses only its entry (and git's stale
record of it, through `git worktree prune`).

The run's own record (`.workspace/runs/<id>/status.json`) is not touched. To
end a run, use `run-end.py` (`make run-end`): it calls this verb, then marks
the run ended and keeps its folder (`dispatch` decision 24).
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as RL  # noqa: E402
from _status_lib import WORKSPACE_ROOT, git, load_repos  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("name", help="the worktree's entry name in the local list")
    args = ap.parse_args()

    try:
        listed = {w["name"]: w for w in RL.read_worktrees()}
    except RL.RunStatusError as e:
        sys.exit(f"remove-worktree: {e}")
    entry = listed.get(args.name)
    if entry is None:
        reg = next((r for r in load_repos() if r["name"] == args.name), None)
        if reg is not None:
            sys.exit(f"remove-worktree: '{args.name}' is a {reg['type']} entry in "
                     "repos.yml, not a work-start worktree. Use delete-repo.")
        sys.exit(f"remove-worktree: no work-start worktree named '{args.name}'. "
                 f"Listed: {', '.join(listed) or '(none)'}")

    path = entry["path"].strip("/")
    d = WORKSPACE_ROOT / path
    parent_rel = entry["parent_repo_path"].strip("/")
    parent_dir = WORKSPACE_ROOT / parent_rel
    if not (parent_dir / ".git").exists():
        sys.exit(f"remove-worktree: parent repo '{parent_rel}' is not present, so "
                 "the worktree cannot be removed cleanly. Restore it (make bootstrap) "
                 "and re-run.")

    # Worktree-safe: a linked worktree's .git is a FILE, not a directory.
    if (d / ".git").exists():
        porcelain = git(["status", "--porcelain"], cwd=d, check=False).stdout.strip()
        if porcelain:
            n = len(porcelain.splitlines())
            print(f"remove-worktree: refusing to remove {path} — dirty: {n} "
                  "uncommitted or untracked file(s).", file=sys.stderr)
            print("Commit or discard that work first. Nothing was changed.", file=sys.stderr)
            return 1
        r = git(["worktree", "remove", str(d)], cwd=parent_dir, check=False)
        if r.returncode != 0:
            print(f"remove-worktree: git worktree remove failed; the entry is kept.\n"
                  f"{r.stderr.strip()}", file=sys.stderr)
            return 1
        print(f"[remove-worktree] removed the worktree at {path}")
    else:
        git(["worktree", "prune"], cwd=parent_dir, check=False)
        print(f"[remove-worktree] {path} was not checked out — dropping the entry only")

    RL.remove_worktree(args.name)
    print(f"[remove-worktree] dropped '{args.name}' from .workspace/runs/{RL.WORKTREES_FILE}")
    print(f"[remove-worktree] kept branch '{entry['branch']}' in {parent_rel}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
