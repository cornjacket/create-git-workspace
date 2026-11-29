#!/usr/bin/env python3
"""Start a background child session on one task, in its own new worktree.

    start-work.py <repo> <task> --title TEXT (--prompt-file FILE | --prompt TEXT)
                  [--base REF] [--keep PATH]...

The leader's work-start verb (`dispatch` 002). It returns as soon as turn 1 is
started; it does not wait for the child.

  1. `add-worktree.py <repo> work/<task>`: a new branch, a worktree beside the
     parent at `<repo>-work-<task>`, and a `type: worktree`, `enabled: false`
     entry in repos.yml (decision 18).
  2. The run directory `.workspace/runs/<YYYY-MM-DD>-<repo>-<task>/`, with the
     prompt as `turns/1.prompt.md` (`001`).
  3. `settings.json`: the parent-instruction lister's `claudeMdExcludes`
     for the worktree (decisions 10 and 12).
  4. A new UUID, written into `status.json` as the session ID before turn 1
     starts (decision 15).
  5. `run-turn.py --run <id> --turn 1`, detached in its own session, so it
     outlives the shell that ran this command. The turn script records the
     turn's start and exit in `status.json`.

THE WRAPPER IS NOT COMMITTED HERE. Step 1 changes `.workspace/repos.yml` and
the README roster. This verb prints the wrapper files it changed, so the
leader can commit them.

THE TITLE IS GIVEN, NOT LOOKED UP. Child repos use different task systems, so
the leader passes the task's title with `--title`. It is written once
(`011` gap 3).

Refusals, all before anything is made: a run directory that already exists,
`claude` not on PATH, a bad repo name or task ID, or a missing prompt.
add-worktree.py then refuses an unregistered repo or an existing branch.
"""
import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import uuid
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
from _instructions_lib import InstructionsError, write_run_settings  # noqa: E402
from _status_lib import WORKSPACE_ROOT, git, load_repos  # noqa: E402

SCRIPTS = Path(__file__).resolve().parent
BRANCH_PREFIX = "work/"


def branch_for(task):
    """The run's branch: `work/<task>` (owner decision worktree-1)."""
    return f"{BRANCH_PREFIX}{task}"


def wrapper_changes():
    """{path: content hash} for every changed or untracked wrapper file.

    Two snapshots, before and after, give the files THIS command changed. A
    file that was already dirty and stays the same is not listed."""
    tracked = git(["diff", "--name-only", "HEAD"], cwd=WORKSPACE_ROOT, check=False).stdout
    untracked = git(["ls-files", "--others", "--exclude-standard"],
                    cwd=WORKSPACE_ROOT, check=False).stdout
    out = {}
    for rel in set((tracked + untracked).splitlines()):
        if not rel.strip():
            continue
        p = WORKSPACE_ROOT / rel
        out[rel] = hashlib.sha1(p.read_bytes()).hexdigest() if p.is_file() else None
    return out


def find_worktree(parent, branch):
    """The repos.yml entry add-worktree made for `branch` off `parent`."""
    repos = load_repos()
    parent_path = next((r["path"].strip("/") for r in repos if r["name"] == parent), parent)
    for r in repos:
        if (r["type"] == "worktree" and r["branch"] == branch
                and r["parent_repo_path"].strip("/") == parent_path):
            return r
    return None


def spawn_turn(rid, rdir, turn=1):
    """Start `run-turn.py` for `turn`, detached; return its PID.

    `start_new_session` puts it in a new session and process group, like
    `setsid`: the end of the caller's shell, its SIGHUP, or a kill of the
    caller's process group does not reach it. Its own output goes to the
    turn's stderr file, ahead of claude's."""
    err = open(rdir / R.stderr_file(turn), "a")
    try:
        proc = subprocess.Popen(
            [sys.executable, str(SCRIPTS / "run-turn.py"), "--run", rid, "--turn", str(turn)],
            cwd=str(rdir), stdin=subprocess.DEVNULL, stdout=err, stderr=err,
            start_new_session=True, close_fds=True)
    finally:
        err.close()
    return proc.pid


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("repo", help="a registered `type: standard` repo")
    ap.add_argument("task", help="the task ID in that repo's task system")
    ap.add_argument("--title", required=True, help="the task's title, written once")
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--prompt-file", metavar="FILE", help="turn 1's prompt (the brief)")
    src.add_argument("--prompt", metavar="TEXT", help="turn 1's prompt, inline")
    ap.add_argument("--base", metavar="REF", help="commit the branch starts from "
                                                  "(default: the parent's branch)")
    ap.add_argument("--keep", action="append", default=[], metavar="PATH",
                    help="an absolute parent instruction file the child still loads")
    a = ap.parse_args(argv)

    # --- refusals, before anything is made ---
    try:
        rid = R.run_id(a.repo, a.task)
        rdir = R.run_dir(rid)
    except R.RunStatusError as e:
        sys.exit(f"start-work: {e}")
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

    # --- 1. the worktree ---
    branch = branch_for(a.task)
    before = wrapper_changes()
    cmd = [sys.executable, str(SCRIPTS / "add-worktree.py"), a.repo, branch]
    if a.base:
        cmd += ["--base", a.base]
    r = subprocess.run(cmd, capture_output=True, text=True)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    if r.returncode != 0:
        sys.exit("start-work: add-worktree failed; no run was started.")
    entry = find_worktree(a.repo, branch)
    if entry is None:
        sys.exit(f"start-work: add-worktree succeeded but no worktree entry for "
                 f"branch {branch} was found in repos.yml.")
    worktree = (WORKSPACE_ROOT / entry["path"]).resolve()
    after = wrapper_changes()
    changed = sorted(p for p in set(before) | set(after)
                     if before.get(p, "absent") != after.get(p, "absent"))

    # --- 2-4. the run directory, settings.json, the session ID ---
    try:
        R.write_atomic(rdir, R.prompt_file(1), prompt)
        write_run_settings(rdir, worktree, keep=a.keep)
        session_id = str(uuid.uuid4())
        R.write_status(rdir, R.new_status(
            repo=a.repo, task=a.task, title=a.title.strip(), worktree=str(worktree),
            branch=branch, session_id=session_id))
    except (R.RunStatusError, InstructionsError, OSError) as e:
        sys.exit(f"start-work: cannot write the run directory {rdir}: {e}\n"
                 f"The worktree stays. Remove it with: "
                 f"make remove-worktree ARGS=\"{entry['name']}\"")

    # --- 5. turn 1, in the background ---
    try:
        driver = spawn_turn(rid, rdir)
    except OSError as e:
        R.turn_exited(rdir, 1, 127, False)
        sys.exit(f"start-work: cannot start the turn script: {e}. The run is stopped.")

    name = R.child_name(a.repo, a.task)
    print()
    print(f"[start-work] started turn 1 of run {rid}")
    print(f"  run directory  {rdir}")
    print(f"  worktree       {worktree}  (branch {branch})")
    print(f"  session        {name}  {session_id}")
    print(f"  turn script    PID {driver}; the claude PID goes into status.json")
    print()
    if changed:
        print("Wrapper files this command changed (not committed; commit them):")
        for p in changed:
            print(f"  {p}")
    else:
        print("Wrapper files this command changed: none")
    return 0


if __name__ == "__main__":
    sys.exit(main())
