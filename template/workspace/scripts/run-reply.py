#!/usr/bin/env python3
"""Send a reply to a run as its next turn, in the background (`dispatch` 004).

    run-reply.py <run-id> --file FILE      make run-reply RUN=<id> FILE=<path>
    run-reply.py <run-id> --file -         make run-reply RUN=<id> FILE=- < reply.md

THE REPLY TEXT COMES FROM A FILE, or from stdin with `--file -`. It is never a
`make` variable's value: a multi-line text with quotes or `$` does not
survive `make` and a shell intact. The file is copied as is.

What it does, for a run whose last turn was `n`:

  1. Takes the run's lock (`_runs_lib.run_locked`), then refuses, with a
     non-zero exit and nothing written or started, if:
       - the run has no directory or no valid status.json;
       - the run has ended (`make run-end`, decision 24);
       - the state is `running` (open question 12: never two turns on one
         session). That includes a MISMATCH: a `running` record whose
         process is gone. `make run-status` shows it; `make run-stop`
         clears it;
       - the run's worktree folder is gone;
       - `claude` is not on PATH;
       - the reply is empty.
  2. Writes the reply as `turns/<n+1>.prompt.md`.
  3. Writes `state: running`, `turn: n+1`, `pid: null` into status.json, so a
     second reply that arrives now is refused.
  4. Starts `run-turn.py --run <id> --turn <n+1> --resume`, detached, and
     returns at once. The turn script runs `claude -p -r <session_id>` from
     the same worktree with the same `settings.json` (decisions 12 and 13),
     records the PID, and sets the end state at the exit (decision 22).

Steps 2-4 run under the lock, so the check and the start are one step.

A `throttled` run (decision 35: the usage limit ended its last turn) takes a
reply like a `waiting` one. That is how the leader continues it after the
reset; nothing resumes it by itself (`015` is deferred).
"""
import argparse
import os
import shutil
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402


class Refused(Exception):
    """The reply was refused; nothing was written or started."""


def read_reply(src):
    if src == "-":
        text = sys.stdin.read()
    else:
        try:
            text = Path(src).read_text()
        except OSError as e:
            raise Refused(f"cannot read the reply file: {e}") from None
    if not text.strip():
        raise Refused("the reply is empty")
    return text


def reply(rid, text, runs_dir=None):
    """Start the next turn of run `rid` with `text`. Returns (turn, driver PID)."""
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
            raise Refused(f"run {rid} has ended. "
                          "Start a new run to continue the work")
        if R.state_of(status) == R.RUNNING:
            pid = R.pid_of(status)
            raise Refused(
                f"run {rid} is running (turn {R.turn_of(status)}"
                + (f", PID {pid}" if pid is not None else "") +
                "). Wait for the turn to end. If `make run-status` shows a "
                "MISMATCH, the turn script died; clear it with "
                f"`make run-stop RUN={rid}`")
        worktree = R.turn_launch(status)[0]
        if not Path(worktree).is_dir():
            raise Refused(f"the run's worktree {worktree} is gone; "
                          "a reply cannot resume the session there")
        if not (rdir / R.SETTINGS_FILE).is_file():
            raise Refused(f"{rdir / R.SETTINGS_FILE} is missing")
        if shutil.which("claude") is None:
            raise Refused("`claude` is not on PATH")

        turn = R.turn_of(status) + 1
        R.write_atomic(rdir, R.prompt_file(turn), text)
        R.turn_started(rdir, turn, None)
        try:
            driver = R.spawn_turn(rid, rdir, turn, resume=True)
        except OSError as e:
            R.turn_exited(rdir, turn, 127, False)
            raise RuntimeError(f"cannot start the turn script: {e}. "
                               f"Turn {turn} is recorded as stopped.") from None
    return turn, driver


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("run", metavar="RUN_ID")
    ap.add_argument("--file", required=True, metavar="FILE",
                    help="the reply text; `-` reads stdin")
    a = ap.parse_args(argv)
    try:
        text = read_reply(a.file)
        turn, driver = reply(a.run, text)
    except Refused as e:
        print(f"run-reply: refused: {e}. Nothing was started.", file=sys.stderr)
        return 1
    except RuntimeError as e:
        print(f"run-reply: {e}", file=sys.stderr)
        return 1
    print(f"[run-reply] started turn {turn} of run {a.run} (resumed session)")
    print(f"  prompt       {R.run_dir(a.run) / R.prompt_file(turn)}")
    print(f"  turn script  PID {driver}; follow it with: make run-status RUN={a.run}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
