#!/usr/bin/env python3
"""Create a short-lived worktree of a registered repo, on a new branch, and register it.

    add-worktree.py <repo> <branch> [--base REF] [--name N] [--path P]

This is work start's worktree verb (`dispatch` decision 18): one branch per run,
on a normal clone, removed at the end of the run with `remove-worktree.py`. It
is NOT the long-lived bare-clone layout of `dogfood` `12`; that verb is not
built.

What it does:

  1. `git worktree add -b <branch> <path> <base>`, run from the parent repo.
     `<base>` defaults to the parent's registered branch.
  2. A `type: worktree` entry in `.workspace/repos.yml`, with
     `parent_repo_path`, written through `_repos_edit` — never by hand.

Defaults: the entry name and the path are `<repo>-<branch>`, with every `/` in
the branch made a `-` (`work/31` -> `alpha-work-31`). The path sits on the
workspace floor, beside the parent, so the wrapper's `/*` ignore covers it and
`guard.sh` protects it like any other child.

THE ENTRY IS `enabled: false`, ON PURPOSE. `dogfood` `12` lists three problems a
worktree entry causes, and all three come from the daily run reading it:

  * the remote run has no pre-cloned checkout for it, so it reads UNAVAILABLE;
  * `routine_registered` has no honest value — one repo is one `sources` line;
  * the rollup reads the branch's history a second time, beside the parent's.

Every one of those readers skips a disabled entry. A short-lived branch's work
reaches the rollup once, under the parent, when the user merges it. `status`
and `guard.sh` read every entry, so the worktree's dirt and its staging guard
are not lost.

The branch must be NEW: one branch per run. An existing branch is refused, so a
second run never lands on an earlier run's commits.
"""
import argparse
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _repos_edit as R  # noqa: E402
from _status_lib import REPOS_YML, WORKSPACE_ROOT, git, refresh_readme  # noqa: E402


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
    if name in entries:
        sys.exit(f"add-worktree: an entry named '{name}' already exists — pass --name.")
    for e in entries.values():
        if (e.get("path") or e["name"]).strip("/") == path:
            sys.exit(f"add-worktree: path '{path}' is already used by "
                     f"'{e['name']}' — pass --path.")
    dest = WORKSPACE_ROOT / path
    if dest.exists():
        sys.exit(f"add-worktree: {dest} already exists. Move it aside or pass --path.")

    base = args.base or parent.get("branch") or "main"

    # Create BEFORE writing the entry: a bad base leaves repos.yml untouched.
    print(f"[add-worktree] git worktree add -b {branch} {path} {base}  (in {parent_path})")
    r = git(["worktree", "add", "-b", branch, str(dest), base], cwd=parent_dir, check=False)
    if r.returncode != 0:
        sys.exit(f"add-worktree: git worktree add failed, repos.yml not modified.\n"
                 f"{r.stderr.strip()}")

    fields = [
        ("name", name),
        ("path", path),
        ("type", "worktree"),
        ("branch", branch),
        ("parent_repo_path", parent_path),
        ("description", json.dumps(
            f"Short-lived work-start worktree of {args.repo} on branch {branch}")),
        # Out of the daily run: see the module docstring.
        ("enabled", "false"),
    ]
    try:
        new_text = R.append_entry(text, R.render_entry(fields))
        R.validate(new_text)
    except R.RepoEditError:
        # Undo the worktree, so a failed registration leaves nothing behind.
        # The branch was made a moment ago and has no commits of its own.
        git(["worktree", "remove", "--force", str(dest)], cwd=parent_dir, check=False)
        git(["branch", "-D", branch], cwd=parent_dir, check=False)
        raise
    REPOS_YML.write_text(new_text)
    print(f"[add-worktree] registered '{name}' (type: worktree, enabled: false) "
          "in .workspace/repos.yml")

    refresh_readme()

    print()
    print("Next:")
    print(f"  * Work in {path}/ on branch {branch}.")
    print(f"  * At the end of the run:  make remove-worktree ARGS=\"{name}\"")
    print("    It removes the worktree and its entry, and keeps the branch.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except R.RepoEditError as e:
        sys.exit(f"add-worktree: {e}")
