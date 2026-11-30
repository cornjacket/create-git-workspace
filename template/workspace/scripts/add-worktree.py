#!/usr/bin/env python3
"""Create a short-lived worktree of a registered repo, on a new branch, and list it.

    add-worktree.py <repo> <branch> [--base REF] [--name N] [--path P] [--run ID]

This is work start's worktree verb (`dispatch` decision 18): one branch per run,
on a normal clone, removed at the end of the run with `remove-worktree.py`. It
is NOT the long-lived bare-clone layout of `dogfood` `12`; that verb is not
built, and its entries stay in `repos.yml`.

What it does:

  1. `git worktree add -b <branch> <path> <base>`, run from the parent repo.
     `<base>` defaults to the parent's registered branch.
  2. An entry in the MACHINE-LOCAL list `.workspace/runs/worktrees.json`
     (`_runs_lib.add_worktree`), with `parent_repo_path` and, from `--run`, the
     run that made it.

IT CHANGES NO TRACKED WRAPPER FILE (decision 20). A run's worktree, branch and
run folder exist only on this machine, so a committed `repos.yml` entry was
wrong on every other one: `bootstrap.sh` failed on its missing branch, and
each run cost two wrapper commits. `repos.yml` and the README roster are not
touched. `status.py` and `guard.sh` read the local list too, so the workspace
still sees the worktree (decision 2's purpose).

Because the entry is not in `repos.yml`, none of the daily run's readers see
it, and `dogfood` `12`'s three problems (remote run UNAVAILABLE, no honest
routine flag, history counted twice) do not arise. The branch's work reaches
the rollup once, under the parent, after the merge.

Defaults: the entry name and the path are `<repo>-<branch>`, with every `/` in
the branch made a `-` (`work/31` -> `alpha-work-31`). The path sits on the
workspace floor, beside the parent, so the wrapper's `/*` ignore covers it and
`guard.sh` protects it like any other child.

The branch must be NEW: one branch per run. An existing branch is refused, so a
second run never lands on an earlier run's commits.
"""
import argparse
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _repos_edit as R  # noqa: E402
import _runs_lib as RL  # noqa: E402
from _status_lib import REPOS_YML, WORKSPACE_ROOT, git  # noqa: E402


def default_name(repo, branch):
    return f"{repo}-{branch.replace('/', '-')}"


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("repo", help="a registered `type: standard` repo")
    ap.add_argument("branch", help="the NEW branch the worktree carries, e.g. work/31")
    ap.add_argument("--base", help="commit the branch starts from "
                                   "(default: the parent's registered branch)")
    ap.add_argument("--name", help="entry name (default: <repo>-<branch>, '/' -> '-')")
    ap.add_argument("--path", help="path relative to the workspace root (default: the name)")
    ap.add_argument("--run", help="the run ID this worktree is for (start-work passes it)")
    args = ap.parse_args()

    text = REPOS_YML.read_text() if REPOS_YML.exists() else "repos: []\n"
    entries = {e["name"]: e for e in R.validate(text)}

    parent = entries.get(args.repo)
    if parent is None:
        known = ", ".join(entries) or "(none)"
        sys.exit(f"add-worktree: no repo named '{args.repo}'. Registered: {known}")
    if parent.get("type", "standard") != "standard":
        sys.exit(f"add-worktree: '{args.repo}' is a {parent['type']} entry. "
                 "A worktree hangs off a `type: standard` repo.")
    parent_path = (parent.get("path") or args.repo).strip("/")
    parent_dir = WORKSPACE_ROOT / parent_path
    # Worktree-safe test, although a standard parent's .git is a directory.
    if not (parent_dir / ".git").exists():
        sys.exit(f"add-worktree: '{args.repo}' is not checked out at {parent_path}. "
                 "Run `make bootstrap` first.")

    branch = args.branch
    if git(["check-ref-format", "--branch", branch], cwd=parent_dir,
           check=False).returncode != 0:
        sys.exit(f"add-worktree: '{branch}' is not a valid branch name.")
    if git(["rev-parse", "--verify", "--quiet", f"refs/heads/{branch}"],
           cwd=parent_dir, check=False).returncode == 0:
        sys.exit(f"add-worktree: branch '{branch}' already exists in '{args.repo}'. "
                 "A work-start worktree takes a new branch: one branch per run.")

    name = args.name or default_name(args.repo, branch)
    if not re.fullmatch(r"[A-Za-z0-9._-]+", name):
        sys.exit(f"add-worktree: '{name}' is not a usable entry name — "
                 "pass --name with letters, digits, '.', '_', '-'.")
    path = (args.path or name).strip("/")
    # Names and paths are unique across repos.yml AND the local list: status
    # and guard.sh read both, so a clash would hide one of the two.
    taken = [(n, (e.get("path") or n).strip("/")) for n, e in entries.items()]
    taken += [(w["name"], w["path"]) for w in RL.read_worktrees()]
    for n, p in taken:
        if n == name:
            sys.exit(f"add-worktree: an entry named '{name}' already exists — pass --name.")
        if p == path:
            sys.exit(f"add-worktree: path '{path}' is already used by '{n}' — pass --path.")
    dest = WORKSPACE_ROOT / path
    if dest.exists():
        sys.exit(f"add-worktree: {dest} already exists. Move it aside or pass --path.")

    base = args.base or parent.get("branch") or "main"

    # Create BEFORE writing the entry: a bad base leaves the list untouched.
    print(f"[add-worktree] git worktree add -b {branch} {path} {base}  (in {parent_path})")
    r = git(["worktree", "add", "-b", branch, str(dest), base], cwd=parent_dir, check=False)
    if r.returncode != 0:
        sys.exit(f"add-worktree: git worktree add failed, nothing was listed.\n"
                 f"{r.stderr.strip()}")

    try:
        RL.add_worktree(name=name, path=path, branch=branch,
                        parent_repo_path=parent_path, run=args.run)
    except (RL.RunStatusError, OSError) as e:
        # Undo the worktree, so a failed listing leaves nothing behind.
        # The branch was made a moment ago and has no commits of its own.
        git(["worktree", "remove", "--force", str(dest)], cwd=parent_dir, check=False)
        git(["branch", "-D", branch], cwd=parent_dir, check=False)
        sys.exit(f"add-worktree: cannot list the worktree: {e}. "
                 "The worktree and branch were removed again.")
    print(f"[add-worktree] listed '{name}' in .workspace/runs/{RL.WORKTREES_FILE} "
          "(machine-local; no wrapper file changed)")

    print()
    print("Next:")
    print(f"  * Work in {path}/ on branch {branch}.")
    if args.run:
        # A work-start run: run-end removes the worktree and also marks the
        # run ended (dispatch 005). remove-worktree alone leaves it open.
        print(f"  * At the end of the run:  make run-end RUN={args.run}")
        print("    It removes the worktree and its entry, keeps the branch, "
              "and marks the run ended.")
    else:
        print(f"  * At the end of the run:  make remove-worktree ARGS=\"{name}\"")
        print("    It removes the worktree and its entry, and keeps the branch.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except R.RepoEditError as e:
        sys.exit(f"add-worktree: {e}")
