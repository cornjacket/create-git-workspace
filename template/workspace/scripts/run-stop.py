#!/usr/bin/env python3
"""Clear a stuck run, or with --kill stop a runaway one (`dispatch` 005).

    run-stop.py <run-id>                make run-stop RUN=<id>
    run-stop.py <run-id> --kill         make run-stop RUN=<id> ARGS=--kill

WITHOUT --kill: clear a stuck run, a `running` record with no live process.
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
null: the turn's exit code was never recorded and is not known. Without
--kill it never kills anything: a run with a live process is refused.

WITH --kill (decision 32): stop a `running` run whose turn is still alive.
It acts on the run's RECORDED PIDs only, never on a name pattern: the turn
script's `turn_pid` and the claude `pid` in status.json
(`_runs_reader.recorded_processes`). A command-line check guards against a
reused PID. Under the run's lock, so no reply starts a turn meanwhile:

  1. SIGTERM to each live recorded process. The turn script passes it on to
     claude and records the exit (128 + 15 = 143).
  2. After --wait seconds (default KILL_WAIT), SIGKILL to any that live.
  3. It marks the run `stopped`, `pid` and `turn_pid` null
     (`_runs_lib.mark_killed`), whatever the turn script wrote.

If no recorded process is alive, --kill does what the verb does without it.
A run written before schema 5 has no `turn_pid`; --kill then stops its
claude PID only, and the turn script records the exit. Any other process
the child started (a test run, a build) is not touched.

After it, the run can take a reply (`make run-reply`) or be ended
(`make run-end`).
"""
import argparse
import os
import signal
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
import _runs_reader as RR  # noqa: E402

KILL_WAIT = 10  # seconds between SIGTERM and SIGKILL


class Refused(Exception):
    """The stop was refused; nothing was changed."""


def _clear_locked(rid, rdir, live):
    """The verb without --kill, with the run's lock held."""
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
                      f"a process without --kill")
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
                      "This verb never kills a process without --kill, and "
                      "--kill stops only the PIDs status.json records")
    return R.mark_stopped(rdir)


def _alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def _signal(pids, sig):
    for pid in pids:
        try:
            os.kill(pid, sig)
        except ProcessLookupError:
            pass


def _wait_gone(pids, seconds):
    """The PIDs in `pids` still alive after up to `seconds`."""
    deadline = time.monotonic() + seconds
    left = [p for p in pids if _alive(p)]
    while left and time.monotonic() < deadline:
        time.sleep(0.1)
        left = [p for p in left if _alive(p)]
    return left


def _kill_locked(rid, rdir, live, wait):
    """--kill with the run's lock held: (record, [(pid, role, signal name)])."""
    try:
        status = R.read_status(rdir)
    except (R.RunStatusError, OSError, ValueError) as e:
        raise Refused(f"run {rid}: {e}") from None
    state = R.state_of(status)
    if state != R.RUNNING:
        raise Refused(f"run {rid} is {state}, not running; there is nothing "
                      "to stop")
    try:
        targets = RR.recorded_processes(rid, status)
    except Exception as e:  # noqa: BLE001 - any failure refuses
        raise Refused(f"cannot check the recorded PIDs: {e}") from None
    if not targets:
        return _clear_locked(rid, rdir, live), []
    pids = [p for p, _role in targets]
    _signal(pids, signal.SIGTERM)
    hard = _wait_gone(pids, wait)
    if hard:
        _signal(hard, signal.SIGKILL)
        left = _wait_gone(hard, 5)
        if left:
            raise Refused(f"PID {', '.join(map(str, left))} of run {rid} is "
                          "still alive after SIGKILL; the record was not changed")
    killed = [(p, role, "SIGKILL" if p in hard else "SIGTERM")
              for p, role in targets]
    return R.mark_killed(rdir), killed


def stop(rid, runs_dir=None, live=True, kill=False, wait=KILL_WAIT):
    """Clear the stuck run `rid`, or with `kill` stop it. Returns
    (the new record, [(pid, role, signal)] of the processes it signalled)."""
    try:
        rdir = R.run_dir(rid, runs_dir)
    except R.RunStatusError as e:
        raise Refused(str(e)) from None
    if not rdir.is_dir():
        raise Refused(f"no run {rid!r} (no directory {rdir})")
    with R.run_locked(rdir):
        if kill:
            return _kill_locked(rid, rdir, live, wait)
        return _clear_locked(rid, rdir, live), []


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("run", metavar="RUN_ID")
    ap.add_argument("--kill", action="store_true",
                    help="stop a running run: signal the turn script and claude "
                         "PIDs that status.json records, then mark it stopped")
    ap.add_argument("--wait", type=float, default=KILL_WAIT, metavar="SECONDS",
                    help=f"with --kill: seconds between SIGTERM and SIGKILL "
                         f"(default {KILL_WAIT})")
    ap.add_argument("--no-live", action="store_true", help="skip `claude agents`")
    a = ap.parse_args(argv)
    try:
        status, killed = stop(a.run, live=not a.no_live, kill=a.kill, wait=a.wait)
    except Refused as e:
        print(f"run-stop: refused: {e}. Nothing was changed.", file=sys.stderr)
        return 1
    for pid, role, sig in killed:
        print(f"[run-stop] run {a.run}: stopped PID {pid} ({role}) with {sig}")
    code = R.exit_code_of(status)
    how = f"exit code {code}" if code is not None else "exit code unknown"
    touched = "its recorded processes were stopped" if killed else \
        "no process was touched"
    print(f"[run-stop] run {a.run}: turn {R.turn_of(status)} recorded as "
          f"{R.state_of(status)} ({how}); {touched}")
    print(f"[run-stop] next: make run-reply RUN={a.run} FILE=<reply.md>, "
          f"or make run-end RUN={a.run}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
