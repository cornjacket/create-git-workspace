#!/usr/bin/env python3
"""Remove a registered worktree and its entry. The branch stays.

    remove-worktree.py <name>

The end-of-run half of `add-worktree.py` (`dispatch` decision 18):

  1. Refuses a dirty worktree: uncommitted changes or untracked files.
  2. `git worktree remove <path>`, run from the parent repo, never `--force`.
  3. Drops the entry from `.workspace/repos.yml` through `_repos_edit`.

THE BRANCH IS KEPT. Its commits live in the parent repo, not in the worktree
folder, so removing the folder loses nothing that was committed. The user
reviews, merges, and deletes the branch. That is why this verb refuses only on
dirt, and not on an unpushed branch the way `delete-repo.py` does.

The worktree goes first and the entry second. If git refuses the removal, the
entry stays, so the workspace still sees the worktree.

A worktree whose folder is already gone loses only its entry (and git's stale
record of it, through `git worktree prune`).
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _repos_edit as R  # noqa: E402
from _status_lib import REPOS_YML, WORKSPACE_ROOT, git, refresh_readme  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("name", help="the worktree's entry name in repos.yml")
    args = ap.parse_args()

    text = REPOS_YML.read_text() if REPOS_YML.exists() else "repos: []\n"
    entries = {e["name"]: e for e in R.validate(text)}
    entry = entries.get(args.name)
    if entry is None:
        known = ", ".join(n for n, e in entries.items() if e.get("type") == "worktree")
        sys.exit(f"remove-worktree: no entry named '{args.name}'. "
                 f"Registered worktrees: {known or '(none)'}")
    if entry.get("type") != "worktree":
        sys.exit(f"remove-worktree: '{args.name}' is a "
                 f"{entry.get('type', 'standard')} entry, not a worktree. "
                 "Use delete-repo for a repo.")

    path = (entry.get("path") or args.name).strip("/")
    d = WORKSPACE_ROOT / path
    parent_rel = (entry.get("parent_repo_path") or "").strip("/")
    parent_dir = WORKSPACE_ROOT / parent_rel
    if not parent_rel or not (parent_dir / ".git").exists():
        sys.exit(f"remove-worktree: parent repo '{parent_rel or '?'}' is not present, so "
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

    new_text = R.remove_entry(text, args.name)
    R.validate(new_text)
    REPOS_YML.write_text(new_text)
    print(f"[remove-worktree] unregistered '{args.name}' from .workspace/repos.yml")
    branch = entry.get("branch")
    if branch:
        print(f"[remove-worktree] kept branch '{branch}' in {parent_rel}")

    refresh_readme()
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except R.RepoEditError as e:
        sys.exit(f"remove-worktree: {e}")
