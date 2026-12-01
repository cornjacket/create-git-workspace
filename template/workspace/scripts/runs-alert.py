#!/usr/bin/env python3
"""The push alert for work-start runs (`dispatch` 011, decisions 21 and 29).

    runs-alert.py [check]    make runs-alert           one check, now
    runs-alert.py install    make runs-alert-install   load the launchd job
    runs-alert.py remove     make runs-alert-remove    unload it, delete its plist

CHECK. Reads the open runs with the reader behind `make runs`
(`_runs_reader.read_runs(live=False)`), compares them with the "last seen"
file `.workspace/runs/.alert-seen.json`, and posts one macOS notification
(`osascript`) per change the owner would act on:

  * a run's (state, turn) changes, and the new state is `waiting`,
    `finished` or `stopped`. The turn is in the key, so a second `waiting`
    after a reply alerts again;
  * a run becomes a MISMATCH (`running`, no live process);
  * a `running` or `waiting` run passes `run_age_limit_minutes` — once per
    crossing, not on every check. A MISMATCH run gets the MISMATCH alert
    only;
  * a run becomes `throttled` (decision 35): "throttled until <time>", or
    "throttled until unknown" when the limit message gave no reset time;
  * a throttled run's `throttled_until` passes: "limit reset: continue with
    make run-reply". Once per run, turn and reset time. A run first seen
    after its reset gets this alert only.

The first check, with no "last seen" file, records what it sees and alerts
for nothing, so an install does not replay old results. With no open run it
posts nothing and reads nothing else; it writes an empty "last seen" file
only when the file is missing or still lists runs, so the next new run is
compared with a real baseline. An ended run drops out of the file. Ending a
run is not a turn outcome and fires no alert.

No Claude call, no tokens: `live=False` keeps `claude agents` off the timer;
the reader's PID check still finds a mismatch. The check never writes a
`status.json`.

Every alert and every error goes to `.workspace/runs/.alert.log`. An error
exits 1 after it is logged; the launchd job has no KeepAlive, so it runs
again at the next interval, not in a loop. Two checks at once: the second
finds the lock held and exits 0.

INSTALL. Writes `~/Library/LaunchAgents/com.git-workspace.<name>.runs-alert.plist`
(one per workspace; `<name>` from `config.yml`) and loads it with
`launchctl bootstrap gui/<uid>`. The job runs `check` every
`run_alert_interval_seconds` (config.yml, default 180) and once at load. All
paths in the plist are absolute: the Python that ran the install, this
script, and the workspace folder. A second install with the same plist and
the job loaded does nothing and exits 0. A changed plist (a new interval, a
moved workspace) is unloaded, rewritten and loaded again. A fresh load
records a new baseline first, so it alerts for nothing already seen.

REMOVE. `launchctl bootout gui/<uid>/<label>` and deletes this workspace's
plist only. With neither loaded nor on disk, it does nothing and exits 0.
It leaves the "last seen" file and the log.

macOS only for install and remove (`launchctl`). Stdlib only, apart from
PyYAML to read `config.yml`.
"""
import argparse
import fcntl
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import traceback
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
import _runs_reader as RR  # noqa: E402

SEEN_FILE = ".alert-seen.json"
LOG_FILE = ".alert.log"
LOCK_FILE = ".alert.lock"
SEEN_SCHEMA = 1
LOG_MAX_BYTES = 512 * 1024       # past this, the log keeps its newer half
ALERT_STATES = (R.WAITING, R.FINISHED, R.STOPPED)
LIMIT_RESET_ALERT = "limit reset: continue with make run-reply"
AGE_STATES = (R.RUNNING, R.WAITING)
OSASCRIPT_TIMEOUT = 10
LABEL_FMT = "com.git-workspace.{}.runs-alert"
_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
# osascript reads the text as arguments, so no quote in a title can break it.
_NOTIFY_SCRIPT = ("on run argv", "display notification (item 1 of argv) "
                  "with title (item 2 of argv)", "end run")


# ---------------------------------------------------------------------------
# Config and the log
# ---------------------------------------------------------------------------
def load_settings():
    """(workspace name, {age limit, alert interval}) from config.yml."""
    from _status_lib import load_config, workspace_name  # PyYAML
    cfg = load_config()
    s = R.watch_settings(cfg)
    s.update(R.watch_settings(cfg, R.ALERT_CONFIG))
    return workspace_name(), s


def log(runs_dir, text):
    """Append one stamped line to the alert log. Never raises."""
    try:
        runs_dir.mkdir(parents=True, exist_ok=True)
        path = runs_dir / LOG_FILE
        if path.exists() and path.stat().st_size > LOG_MAX_BYTES:
            data = path.read_bytes()
            cut = data.find(b"\n", len(data) // 2) + 1
            R.write_atomic(runs_dir, LOG_FILE, data[cut:].decode("utf-8", "replace"))
        stamp = datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")
        with open(path, "a") as fh:
            fh.write(f"{stamp} {text}\n")
    except OSError:
        pass


# ---------------------------------------------------------------------------
# The check
# ---------------------------------------------------------------------------
def read_seen(runs_dir):
    """The "last seen" runs map, or None when there is no usable file.

    An unreadable file is logged and treated as missing: the check then
    records a new baseline and alerts for nothing."""
    path = runs_dir / SEEN_FILE
    if not path.exists():
        return None
    try:
        data = json.loads(path.read_text())
        if data.get("schema") != SEEN_SCHEMA or not isinstance(data.get("runs"), dict):
            raise ValueError(f"not a schema {SEEN_SCHEMA} file")
        return data["runs"]
    except (OSError, ValueError, AttributeError) as e:
        log(runs_dir, f"ERROR {SEEN_FILE} unreadable ({e}); recording a new baseline")
        return None


def write_seen(runs_dir, runs):
    body = json.dumps({"schema": SEEN_SCHEMA, "checked_at": R.now_iso(),
                       "runs": runs}, indent=2, sort_keys=True) + "\n"
    R.write_atomic(runs_dir, SEEN_FILE, body)


def snapshot(v, limit_minutes):
    """The "last seen" entry for one run's view."""
    if v["status"] is None:
        return {"error": v["error"]}
    state = R.state_of(v["status"])
    over = (state in AGE_STATES and not v["mismatch"] and not v["starting"]
            and (v["age_seconds"] or 0) > limit_minutes * 60)
    return {"state": state, "turn": R.turn_of(v["status"]),
            "mismatch": bool(v["mismatch"]), "over": over,
            "until": v["throttled_until"], "reset": bool(v["limit_reset"])}


def changes(prev, cur, limit_minutes):
    """The alert words for one run: [] or e.g. ["waiting"], ["MISMATCH"].

    `prev` is the run's last-seen entry, or None for a run not seen before."""
    if "error" in cur:
        return []
    same_turn = (prev is not None and "error" not in prev
                 and prev.get("state") == cur["state"]
                 and prev.get("turn") == cur["turn"]
                 and prev.get("until") == cur.get("until"))
    out = []
    if cur["state"] == R.THROTTLED:
        if cur.get("reset"):
            if not (same_turn and prev.get("reset")):
                out.append(LIMIT_RESET_ALERT)
        elif not same_turn:
            out.append(f"throttled until {RR.format_until(cur.get('until'))}")
    elif not same_turn and cur["state"] in ALERT_STATES:
        out.append(cur["state"])
    if cur["mismatch"] and not (same_turn and prev.get("mismatch")):
        out.append("MISMATCH")
    if cur["over"] and not (same_turn and prev.get("over")):
        out.append(f"{cur['state']}, over {limit_minutes}m")
    return out


def notify(title, message):
    """Post one notification with osascript. Returns None, or why it failed."""
    if shutil.which("osascript") is None:
        return "osascript is not on PATH"
    argv = ["osascript"]
    for line in _NOTIFY_SCRIPT:
        argv += ["-e", line]
    try:
        r = subprocess.run(argv + [message, title], capture_output=True, text=True,
                           timeout=OSASCRIPT_TIMEOUT, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError) as e:
        return f"osascript did not run: {e}"
    if r.returncode != 0:
        return f"osascript failed: {(r.stderr.strip() or str(r.returncode))[-200:]}"
    return None


def check(runs_dir=None, record_only=False, settings=None, now=None):
    """One check. Returns the number of alerts posted (or that failed to post)."""
    runs_dir = Path(runs_dir or R.RUNS_DIR)
    name, s = settings or load_settings()
    limit = s["run_age_limit_minutes"]
    data = RR.read_runs(runs_dir, live=False, now=now)
    seen = read_seen(runs_dir)
    if not data["runs"]:
        if seen is None or seen:
            write_seen(runs_dir, {})
        return 0
    cur = {v["id"]: snapshot(v, limit) for v in data["runs"]}
    posted = 0
    if seen is not None and not record_only:
        for v in data["runs"]:
            prev = seen.get(v["id"])
            if "error" in cur[v["id"]]:
                if prev is None or "error" not in prev:
                    log(runs_dir, f"ERROR {v['id']}: unreadable record: {v['error']}")
                continue
            f = R.list_fields(v["status"])
            for what in changes(prev, cur[v["id"]], limit):
                title = f"{name}: {f['repo']} {what}"
                message = f"{f['title']} (task {f['task']}, turn {f['turn']})"
                why = notify(title, message)
                log(runs_dir, f"ALERT {v['id']}: {title} — {message}" +
                    (f" [not shown: {why}]" if why else ""))
                posted += 1
    write_seen(runs_dir, cur)
    return posted


def locked_check(runs_dir=None, record_only=False):
    """`check` under the alert lock. Exit code: 0, or 1 after a logged error."""
    runs_dir = Path(runs_dir or R.RUNS_DIR)
    try:
        if not runs_dir.is_dir():
            runs_dir.mkdir(parents=True, exist_ok=True)
        with open(runs_dir / LOCK_FILE, "a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return 0  # another check is running; it covers this one
            check(runs_dir, record_only=record_only)
        return 0
    except Exception as e:  # noqa: BLE001 — a timer job must log, not crash
        log(runs_dir, f"ERROR check failed: {type(e).__name__}: {e} | " +
            " / ".join(traceback.format_exc().strip().splitlines()[-3:]))
        print(f"runs-alert: {e} (logged in {runs_dir / LOG_FILE})", file=sys.stderr)
        return 1


# ---------------------------------------------------------------------------
# Install and remove
# ---------------------------------------------------------------------------
def label_for(name):
    if not _NAME_RE.match(name or ""):
        raise SystemExit(f"runs-alert: the workspace name {name!r} cannot be a "
                         "launchd label (letters, digits, '.', '_', '-' only)")
    return LABEL_FMT.format(name)


def plist_path(label):
    return Path.home() / "Library" / "LaunchAgents" / f"{label}.plist"


def plist_body(label, interval):
    """The plist bytes: absolute paths only (launchd has no working folder)."""
    py = os.path.abspath(sys.executable)
    root = R.WORKSPACE_DIR.parent
    log_path = R.RUNS_DIR / LOG_FILE
    return plistlib.dumps({
        "Label": label,
        "ProgramArguments": [py, str(Path(__file__).resolve()), "check"],
        "WorkingDirectory": str(root),
        "StartInterval": interval,
        "RunAtLoad": True,
        "StandardOutPath": str(log_path),
        "StandardErrorPath": str(log_path),
        "EnvironmentVariables": {
            "PATH": f"{os.path.dirname(py)}:/usr/bin:/bin:/usr/sbin:/sbin"},
    })


def launchctl(*args):
    r = subprocess.run(["launchctl", *args], capture_output=True, text=True,
                       stdin=subprocess.DEVNULL)
    return r.returncode, (r.stderr.strip() or r.stdout.strip())


def need_launchctl():
    if shutil.which("launchctl") is None:
        raise SystemExit("runs-alert: `launchctl` is not on PATH; the push "
                         "alert is a macOS launchd job")


def install():
    need_launchctl()
    name, s = load_settings()
    label, domain = label_for(name), f"gui/{os.getuid()}"
    path, interval = plist_path(label), s["run_alert_interval_seconds"]
    body = plist_body(label, interval)
    same = path.exists() and path.read_bytes() == body
    loaded = launchctl("print", f"{domain}/{label}")[0] == 0
    if same and loaded:
        print(f"runs-alert: already installed, unchanged: {label}\n  plist: {path}")
        return 0
    if loaded:
        rc, err = launchctl("bootout", f"{domain}/{label}")
        if rc != 0:
            sys.exit(f"runs-alert: launchctl bootout {domain}/{label} failed: {err}")
    R.write_atomic(path.parent, path.name, body.decode())
    # A fresh baseline: the job's first run (RunAtLoad) must not replay what
    # happened while no job was loaded.
    if locked_check(record_only=True) != 0:
        print("runs-alert: the baseline check failed; see the log", file=sys.stderr)
    rc, err = launchctl("bootstrap", domain, str(path))
    if rc != 0:
        sys.exit(f"runs-alert: launchctl bootstrap {domain} {path} failed: {err}\n"
                 "  the plist is written; run `make runs-alert-remove` to clean up")
    verb = "updated" if loaded else "installed"
    print(f"runs-alert: {verb}: {label}\n"
          f"  plist:  {path}\n"
          f"  every:  {interval}s (run_alert_interval_seconds), and once now\n"
          f"  runs:   {sys.executable} {Path(__file__).resolve()} check\n"
          f"  log:    {R.RUNS_DIR / LOG_FILE}\n"
          f"  loaded: launchctl bootstrap {domain}")
    return 0


def remove():
    need_launchctl()
    from _status_lib import workspace_name  # PyYAML
    label, domain = label_for(workspace_name()), f"gui/{os.getuid()}"
    path = plist_path(label)
    loaded = launchctl("print", f"{domain}/{label}")[0] == 0
    if not loaded and not path.exists():
        print(f"runs-alert: not installed, nothing to remove: {label}")
        return 0
    if loaded:
        rc, err = launchctl("bootout", f"{domain}/{label}")
        if rc != 0:
            sys.exit(f"runs-alert: launchctl bootout {domain}/{label} failed: {err}")
    if path.exists():
        path.unlink()
    print(f"runs-alert: removed: {label}\n"
          f"  unloaded: {'yes (launchctl bootout)' if loaded else 'was not loaded'}\n"
          f"  deleted:  {path}")
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("action", nargs="?", default="check",
                   choices=("check", "install", "remove"))
    a = p.parse_args(argv)
    if a.action == "install":
        return install()
    if a.action == "remove":
        return remove()
    return locked_check()


if __name__ == "__main__":
    sys.exit(main())
