"""The run reader: every run's record, plus the live view (`dispatch` 004).

    read_runs()          every open run under .workspace/runs/, as views;
                         `include_ended=True` adds the ended ones
    read_run(rid)        one run, with the last turn's result text and files
    run_processes(...)   the live processes of one run, for `make run-stop`
    recorded_processes(...) the run's live recorded PIDs, for `--kill`

`make runs`, `make run-status` and `make run-reply` use it, and `011` (the
watch view and the `launchd` push alert, decision 21) reuses it as is: one
reader, so the views cannot disagree.

TWO SOURCES, ONE RECORD (decision 14):

  * The record is each run's `status.json`, read through `_runs_lib.py`. Runs
    whose process has exited are listed too. This module names no
    status.json field; `_runs_lib` does.
  * The live view is `claude agents --json`. A run matches an entry on its
    session ID, or on its `child:<repo>:<task>` name when the entry has no
    session ID. It adds "running now" and the PID. No field of the record
    comes only from it.

THE READER NEVER WRITES. It does not rewrite `status.json`, even when the
record and the live view disagree. It reports the disagreement instead:

  * MISMATCH: the record says `running`, but no live entry matches and the
    record's PID is not a live `claude` process. Only a turn script killed
    with SIGKILL (or a crashed machine) leaves this (decision 22).
  * THROTTLED (decision 35): `throttled_until` is the reset time, and
    `limit_reset` turns true once it has passed. The reader never resumes a
    run; `make run-reply` does.
  * STARTING: the record says `running` with no PID yet, and it was written
    less than STARTING_GRACE seconds ago. The launch and a reply write
    `running` just before the turn script starts and records the PID, so a
    reader can catch that moment. It is not a mismatch.

ENDED RUNS (`005`, decision 24). Ending a run removes its worktree and sets
`ended_at`; the folder stays. `read_runs` leaves ended runs out unless
`include_ended=True`, and counts them in `hidden_ended`. Each view carries
`ended` and `ended_at`, so a caller that asks for all can tell them apart. An
unreadable record is never hidden: nothing says it ended.

NO `claude` ON PATH. The reader still works from the files. The live view is
marked unavailable, with the reason, and no run is called a mismatch on the
live view's evidence alone: the PID check still applies.

Stdlib only, like `_runs_lib.py`.
"""
import json
import os
import shutil
import subprocess
from datetime import datetime, timezone
from pathlib import Path

import _runs_lib as R

READER_SCHEMA = 1        # the shape of `to_json` output; bump on a breaking change
STARTING_GRACE = 30      # seconds a `running` record may have no PID yet
AGENTS_TIMEOUT = 15      # seconds to wait for `claude agents --json`


# ---------------------------------------------------------------------------
# The live view
# ---------------------------------------------------------------------------
def live_view(timeout=AGENTS_TIMEOUT):
    """(entries, error) from `claude agents --json`.

    `entries` is a list of dicts, or None when the view is unavailable;
    `error` then says why. Never raises."""
    if shutil.which("claude") is None:
        return None, "`claude` is not on PATH"
    try:
        r = subprocess.run(["claude", "agents", "--json"], capture_output=True,
                           text=True, timeout=timeout, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError) as e:
        return None, f"`claude agents --json` did not run: {e}"
    if r.returncode != 0:
        why = (r.stderr.strip().splitlines() or [f"exit {r.returncode}"])[-1]
        return None, f"`claude agents --json` failed: {why}"
    try:
        data = json.loads(r.stdout)
    except ValueError:
        return None, "`claude agents --json` printed no JSON"
    if not isinstance(data, list):
        return None, "`claude agents --json` did not print a list"
    return [e for e in data if isinstance(e, dict)], None


def match_live(status, entries):
    """The `claude agents` entry for this run, or None.

    The session ID decides. The name only decides for an entry with no
    session ID: two runs of one task on two days share a name."""
    if not entries:
        return None
    name, session_id = R.live_keys(status)
    for e in entries:
        if e.get("sessionId") == session_id:
            return e
    for e in entries:
        if not e.get("sessionId") and e.get("name") == name:
            return e
    return None


def pid_is_claude(pid):
    """True if `pid` is a live process whose command names `claude`.

    The command check guards against a reused PID after a SIGKILL."""
    if not isinstance(pid, int) or pid <= 0:
        return False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        pass
    try:
        cmd = subprocess.run(["ps", "-p", str(pid), "-o", "command="],
                             capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return True  # no ps: the process exists, trust it
    return "claude" in cmd


# ---------------------------------------------------------------------------
# One run
# ---------------------------------------------------------------------------
def _age_seconds(status, now):
    return max(0, int((now - R.updated_at_of(status)).total_seconds()))


def format_age(seconds):
    """A short age: `45s`, `12m`, `3h`, `2d`."""
    if seconds is None:
        return "-"
    for unit, size in (("d", 86400), ("h", 3600), ("m", 60)):
        if seconds >= size:
            return f"{seconds // size}{unit}"
    return f"{seconds}s"


def format_until(iso, now=None):
    """A `throttled_until` value for people, in local time.

    `17:00` on the same local day as `now`, `Dec 03 17:00` in the same
    year, else `2027-01-02 17:00`; `unknown` for None (the limit message
    gave no reset time, decision 35)."""
    if iso is None:
        return "unknown"
    at = datetime.fromisoformat(iso).astimezone()
    today = (now or datetime.now(timezone.utc)).astimezone().date()
    if at.date() == today:
        return at.strftime("%H:%M")
    return at.strftime("%b %d %H:%M" if at.year == today.year else "%Y-%m-%d %H:%M")


def view_run(rdir, entries, live_error=None, now=None):
    """The view of one run directory: a dict (see `to_json` for the keys).

    Never raises for a bad run: an unreadable record is reported in `error`
    with `status: None`, so one broken run does not hide the others."""
    rdir = Path(rdir)
    now = now or datetime.now(timezone.utc)
    v = {"id": rdir.name, "dir": str(rdir), "status": None, "error": None,
         "age_seconds": None, "live": None, "running_now": False,
         "mismatch": False, "starting": False, "note": None,
         "ended": False, "ended_at": None,
         "throttled_until": None, "limit_reset": False}
    try:
        status = R.read_status(rdir)
    except FileNotFoundError:
        v["error"] = f"no {R.STATUS_FILE}"
        return v
    except (R.RunStatusError, OSError, ValueError) as e:
        v["error"] = str(e)
        return v
    v["status"] = status
    v["age_seconds"] = _age_seconds(status, now)
    ended_at = R.ended_at_of(status)
    v["ended"] = ended_at is not None
    v["ended_at"] = ended_at.isoformat() if ended_at is not None else None
    until = R.throttled_until_of(status)
    v["throttled_until"] = until.isoformat() if until is not None else None
    v["limit_reset"] = (R.state_of(status) == R.THROTTLED and until is not None
                        and now >= until)

    entry = match_live(status, entries)
    pid = R.pid_of(status)
    if entry is not None:
        v["live"] = {"source": "claude agents", "pid": entry.get("pid"),
                     "status": entry.get("status")}
    elif pid is not None and pid_is_claude(pid):
        v["live"] = {"source": "pid", "pid": pid, "status": None}
    v["running_now"] = v["live"] is not None

    if R.state_of(status) == R.RUNNING and not v["running_now"]:
        if pid is None and v["age_seconds"] < STARTING_GRACE:
            v["starting"] = True
            v["note"] = "starting: the turn script has not recorded a PID yet"
        else:
            v["mismatch"] = True
            v["note"] = ("mismatch: status.json says running, but no live "
                         "claude process matches" +
                         (f" (PID {pid} is gone)" if pid is not None else
                          " (no PID recorded)"))
            if live_error:
                v["note"] += "; live view unavailable"
    return v


def run_ids(runs_dir=None):
    """Every run directory's name, oldest first (names start with the date)."""
    d = Path(runs_dir or R.RUNS_DIR)
    if not d.is_dir():
        return []
    return sorted(p.name for p in d.iterdir()
                  if p.is_dir() and not p.name.startswith("."))


def read_runs(runs_dir=None, live=True, now=None, include_ended=False):
    """Every open run, with the live view. The reader behind `make runs` and `011`.

    Returns {"live_view": {"available", "error"}, "runs": [view, ...],
    "include_ended": bool, "hidden_ended": n}. Ended runs are left out and
    counted in `hidden_ended` unless `include_ended` (decision 24).
    `live=False` skips `claude agents` (the PID check still runs)."""
    entries, error = live_view() if live else (None, "not asked for")
    now = now or datetime.now(timezone.utc)
    runs = [view_run(R.run_dir(rid, runs_dir), entries, error, now)
            for rid in run_ids(runs_dir)]
    shown = runs if include_ended else [v for v in runs if not v["ended"]]
    return {"live_view": {"available": entries is not None, "error": error},
            "runs": shown, "include_ended": include_ended,
            "hidden_ended": len(runs) - len(shown)}


def run_processes(rid, status):
    """[(pid, command)] of every live process that belongs to run `rid`.

    A process belongs to the run if its command line holds the run's session
    ID (a `claude -p` turn), or names `run-turn.py` with `--run <rid>` (the
    turn script). The calling process is skipped. Raises OSError if `ps`
    cannot be read: a caller that must prove no process is alive cannot
    treat "no answer" as "none"."""
    _name, session_id = R.live_keys(status)
    r = subprocess.run(["ps", "-A", "-o", "pid=,command="], capture_output=True,
                       text=True, timeout=10)
    if r.returncode != 0:
        raise OSError(f"`ps` failed: {r.stderr.strip() or r.returncode}")
    out = []
    for line in r.stdout.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) != 2 or not parts[0].isdigit():
            continue
        pid, cmd = int(parts[0]), parts[1]
        if pid == os.getpid():
            continue
        if session_id in cmd or is_turn_script(cmd, rid):
            out.append((pid, cmd))
    return out


def is_turn_script(cmd, rid):
    """True if the command line `cmd` is `run-turn.py ... --run <rid>`."""
    argv = cmd.split()
    return any(a.endswith("run-turn.py") for a in argv) and any(
        argv[i] == "--run" and i + 1 < len(argv) and argv[i + 1] == rid
        for i in range(len(argv)))


def pid_command(pid):
    """The command line of live process `pid`, or None if there is none.

    Raises OSError if `ps` cannot be run."""
    if not isinstance(pid, int) or pid <= 0:
        return None
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return None
    except PermissionError:
        pass
    r = subprocess.run(["ps", "-p", str(pid), "-o", "command="],
                       capture_output=True, text=True, timeout=5)
    return r.stdout.strip() or None


def recorded_processes(rid, status):
    """[(pid, role)] of the run's RECORDED processes that are alive now.

    `run-stop --kill` (decision 32) acts on these only. The PIDs come from
    the record: `turn_pid` (role `turn script`) and `pid` (role `claude`).
    A name pattern never selects a process. The command line is checked
    only so that a reused PID is not taken for the run's: the turn script's
    must be `run-turn.py --run <rid>`, claude's must hold the session ID.
    Raises OSError if `ps` cannot be run."""
    _name, session_id = R.live_keys(status)
    out = []
    for pid, role, owns in (
            (R.turn_pid_of(status), "turn script", lambda c: is_turn_script(c, rid)),
            (R.pid_of(status), "claude", lambda c: session_id in c)):
        cmd = pid_command(pid)
        if cmd is not None and owns(cmd):
            out.append((pid, role))
    return out


def turn_files(rdir, status):
    """[(turn, kind, path)] for every turn file that exists, by turn."""
    out = []
    for n in range(1, R.turn_of(status) + 1):
        for kind, rel in (("prompt", R.prompt_file(n)), ("result", R.result_file(n)),
                          ("stderr", R.stderr_file(n))):
            p = Path(rdir) / rel
            if p.exists():
                out.append((n, kind, str(p)))
    return out


def read_run(rid, runs_dir=None, live=True, now=None):
    """One run's view, plus `result_text` and `turn_files`.

    `result_text` is the last exited turn's `result` string (the child's
    final message, which holds its question when the run is `waiting`), or
    None. Raises RunStatusError for a bad run ID or a missing directory."""
    rdir = R.run_dir(rid, runs_dir)
    if not rdir.is_dir():
        raise R.RunStatusError(f"no run {rid!r} (no directory {rdir})")
    entries, error = live_view() if live else (None, "not asked for")
    v = view_run(rdir, entries, error, now)
    v["live_view"] = {"available": entries is not None, "error": error}
    v["result_text"], v["turn_files"] = None, []
    if v["status"] is not None:
        rf = R.result_file_of(v["status"])
        if rf:
            v["result_text"] = R.read_result(rdir / rf)[1]
        v["turn_files"] = [{"turn": n, "kind": k, "path": p}
                           for n, k, p in turn_files(rdir, v["status"])]
    return v


def to_json(data):
    """The `--json` form of `read_runs` or `read_run` output.

    Each run is {id, dir, status (the whole record, or null), error,
    age_seconds, live {source, pid, status} or null, running_now, mismatch,
    starting, note, ended, ended_at, throttled_until (ISO or null),
    limit_reset (true once a throttled run's reset time has passed)};
    `read_run` adds result_text and turn_files. `read_runs` output also has
    include_ended and hidden_ended. These keys were added without a
    READER_SCHEMA bump: no key changed."""
    return json.dumps(dict(data, reader_schema=READER_SCHEMA), indent=2) + "\n"
