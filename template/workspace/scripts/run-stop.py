#!/usr/bin/env python3
"""Clear a stuck run: a `running` record with no live process (`dispatch` 005).

    run-stop.py <run-id>                make run-stop RUN=<id>

A turn script killed with SIGKILL (or a crashed machine) writes no exit
record, so its run stays `running` and `make runs` shows a MISMATCH (`004`).
A reply refuses a `running` run (decision 23), so the run is stuck. This verb
is the way out (decision 24, the owner's runs-19 answer).

Under the run's lock (`_runs_lib.run_locked`), it refuses, with a non-zero
exit and nothing changed, unless ALL of these hold:

  1. the reader (`_runs_reader.view_run`) shows the run as a MISMATCH:
     state `running`, no matching `claude agents` entry, and the recorded PID
     is not a live `claude` process. A `starting` run (no PID yet, written
     less than STARTING_GRACE seconds ago) is refused;
  2. no live process belongs to the run: no command line holds its session
     ID, and no `run-turn.py --run <id>` runs (`_runs_reader.run_processes`).
     If `ps` cannot be read, it refuses.

Then it writes `state: stopped`, `pid: null` (decision 16). `exit_code` stays
null: the turn's exit code was never recorded and is not known.

IT NEVER KILLS ANYTHING. A run with a live process is refused; stop that
process yourself, and the turn script records the exit as usual.

After it, the run can take a reply (`make run-reply`) or be ended
(`make run-end`).
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
import _runs_reader as RR  # noqa: E402


class Refused(Exception):
    """The stop was refused; nothing was changed."""


def stop(rid, runs_dir=None, live=True):
    """Mark the stuck run `rid` stopped. Returns the new record."""
    try:
        rdir = R.run_dir(rid, runs_dir)
    except R.RunStatusError as e:
        raise Refused(str(e)) from None
    if not rdir.is_dir():
        raise Refused(f"no run {rid!r} (no directory {rdir})")
    with R.run_locked(rdir):
        entries, error = RR.live_view() if live else (None, "not asked for")
        v = RR.view_run(rdir, entries, error)
        if v["status"] is None:
            raise Refused(f"run {rid}: {v['error']}")
        state = R.state_of(v["status"])
        if state != R.RUNNING:
            raise Refused(f"run {rid} is {state}, not running; there is nothing "
                          "to clear")
        if v["running_now"]:
            raise Refused(f"run {rid} is running now (PID {v['live']['pid']}, "
                          f"from {v['live']['source']}). This verb never kills "
                          "a process")
        if v["starting"]:
            raise Refused(f"run {rid} is starting: {v['note']}. Try again in "
                          f"{RR.STARTING_GRACE} s")
        if not v["mismatch"]:
            raise Refused(f"run {rid} is not shown as a MISMATCH")
        try:
            procs = RR.run_processes(rid, v["status"])
        except Exception as e:  # noqa: BLE001 - any failure refuses
            raise Refused(f"cannot list processes to prove none is alive: {e}") from None
        if procs:
            shown = "; ".join(f"PID {p}: {c[:100]}" for p, c in procs)
            raise Refused(f"a process of run {rid} is still alive ({shown}). "
                          "This verb never kills a process")
        return R.mark_stopped(rdir)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("run", metavar="RUN_ID")
    ap.add_argument("--no-live", action="store_true", help="skip `claude agents`")
    a = ap.parse_args(argv)
    try:
        status = stop(a.run, live=not a.no_live)
    except Refused as e:
        print(f"run-stop: refused: {e}. Nothing was changed.", file=sys.stderr)
        return 1
    print(f"[run-stop] run {a.run}: turn {R.turn_of(status)} recorded as "
          f"{R.state_of(status)} (exit code unknown); no process was touched")
    print(f"[run-stop] next: make run-reply RUN={a.run} FILE=<reply.md>, "
          f"or make run-end RUN={a.run}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
