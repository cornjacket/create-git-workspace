#!/usr/bin/env python3
"""List the work-start runs, or show one run (`dispatch` 004).

    runs.py list [--all] [--json] [--no-live]   make runs    ARGS="--all --json"
    runs.py list --watch [--interval N] [--count N] [--all] [--no-live]
                                                 make runs    ARGS=--watch
    runs.py show <run-id> [--json] [--no-live]   make run-status RUN=<id>

`list` prints one line per run directory under `.workspace/runs/`: run ID,
repo, task, title, state, turn, age since `updated_at`, and the live PID.
Runs whose process has exited are listed too; the record is `status.json`,
not `claude agents` (decision 14). ENDED runs (`make run-end`, decision 24)
are hidden, with a count, unless `--all` is given; then their STATE reads
`<state>/ended`.

`show` prints one run's whole record, the live view, the last turn's
`result` text when the run is `waiting`, `finished` or `throttled` (a waiting
run's text holds its question; a throttled run's, the limit message), and
the paths of every turn file. A throttled run's STATE reads `throttled until
<reset time>` in both `list` forms (decision 35).

`list --watch` is `011`'s watch view (decision 21): it redraws one line per
open run every N seconds until Ctrl-C. See `watch` below.

`--json` prints the reader's output (`_runs_reader.to_json`) instead of a
table. `011` reads that, not the table. `--no-live` skips `claude agents`.

Read-only: neither form writes anything. A `running` record with no live
process is shown as a MISMATCH and left as it is. Exit code: 0, or 1 for a
bad run ID or a run with no directory.
"""
import argparse
import os
import signal
import sys
import time
from datetime import datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
import _runs_reader as RR  # noqa: E402
import _runs_tokens as RT  # noqa: E402

TITLE_WIDTH = 40


def _clip(text, width):
    text = " ".join(str(text).split())
    return text if len(text) <= width else text[:width - 1] + "…"


def live_line(lv):
    if lv["available"]:
        return "live view: claude agents --json"
    return f"live view: unavailable ({lv['error']}); showing the records only"


def pid_cell(v):
    if v["live"] is not None:
        return str(v["live"]["pid"])
    if v["mismatch"]:
        return "MISMATCH"
    if v["starting"]:
        return "starting"
    return "-"


def state_cell(v, f):
    """The STATE cell. A throttled run shows its reset time (decision 35):
    `throttled until 17:00`, or `throttled until unknown`."""
    state = f["state"]
    if state == R.THROTTLED:
        state = f"{state} until {RR.format_until(v['throttled_until'])}"
    return f"{state}/ended" if v["ended"] else state


def print_list(data):
    runs = data["runs"]
    hidden = data.get("hidden_ended", 0)
    print(live_line(data["live_view"]))
    if not runs:
        print(f"no open runs in {R.RUNS_DIR}" if hidden else f"no runs in {R.RUNS_DIR}")
        if hidden:
            print(f"{hidden} ended run(s) hidden; show them with: make runs ARGS=--all")
        return
    head = ["RUN", "REPO", "TASK", "TITLE", "STATE", "TURN", "AGE", "PID"]
    rows = []
    for v in runs:
        if v["status"] is None:
            rows.append([v["id"], "-", "-", f"(unreadable: {_clip(v['error'], 30)})",
                         "?", "-", "-", "-"])
            continue
        f = R.list_fields(v["status"])
        rows.append([v["id"], f["repo"], f["task"], _clip(f["title"], TITLE_WIDTH),
                     state_cell(v, f), str(f["turn"]), RR.format_age(v["age_seconds"]),
                     pid_cell(v)])
    widths = [max(len(r[i]) for r in rows + [head]) for i in range(len(head))]
    for r in [head] + rows:
        print("  ".join(c.ljust(w) for c, w in zip(r, widths)).rstrip())
    for v in runs:
        if v["note"] and v["mismatch"]:
            print(f"{v['id']}: {v['note']}; clear it with: make run-stop RUN={v['id']}")
    if hidden:
        print(f"{hidden} ended run(s) hidden; show them with: make runs ARGS=--all")


def print_show(v):
    print(f"run       {v['id']}")
    print(f"directory {v['dir']}")
    print(live_line(v["live_view"]))
    if v["status"] is None:
        print(f"record    unreadable: {v['error']}")
        return
    print()
    print("record (status.json):")
    width = max(len(n) for n in R.FIELD_NAMES)
    for n in R.FIELD_NAMES:
        print(f"  {n.ljust(width)}  {v['status'][n]}")
    print(f"  {'age'.ljust(width)}  {RR.format_age(v['age_seconds'])} since updated_at")
    print()
    if v["ended"]:
        if R.is_on_main(v["status"]):
            print(f"ended: yes, at {v['ended_at']}. It ran on main; nothing was "
                  "removed.")
        else:
            print(f"ended: yes, at {v['ended_at']}. The worktree was removed; the "
                  f"branch {R.branch_of(v['status'])} was kept.")
    if v["live"] is not None:
        how = v["live"]["source"]
        extra = f", {v['live']['status']}" if v["live"]["status"] else ""
        print(f"running now: PID {v['live']['pid']} (from {how}{extra})")
    elif v["note"]:
        print("running now: no. " + v["note"].replace("mismatch:", "MISMATCH:", 1)
              if v["mismatch"] else f"running now: {v['note']}")
    else:
        print("running now: no")
    state = R.state_of(v["status"])
    if state == R.THROTTLED:
        until = v["throttled_until"]
        print(f"throttled: the usage limit ended turn {R.turn_of(v['status'])}; "
              + (f"it resets at {RR.format_until(until)}"
                 + (" (passed)" if v["limit_reset"] else "")
                 if until is not None else "the reset time is unknown"))
    if state in (R.WAITING, R.FINISHED, R.THROTTLED):
        rf = R.result_file_of(v["status"])
        label = {R.WAITING: "question (the last turn's result)",
                 R.THROTTLED: "the limit message (the last turn's result)"}.get(
                     state, "the last turn's result")
        print()
        print(f"{label}, {rf}:")
        print("-" * 72)
        print(v["result_text"] if v["result_text"] is not None
              else "(no result text in the file)")
        print("-" * 72)
    print()
    print("turn files:")
    for t in v["turn_files"]:
        print(f"  {t['turn']:>3}  {t['kind']:<6}  {t['path']}")
    if v["ended"]:
        return
    if v["mismatch"]:
        print()
        print(f"clear the stuck record with: make run-stop RUN={v['id']}")
    elif state == R.WAITING:
        print()
        print(f"reply with: make run-reply RUN={v['id']} FILE=<reply.md>")
    elif state == R.THROTTLED:
        print()
        print(("the limit has reset; " if v["limit_reset"] else "after the reset, ")
              + f"continue with: make run-reply RUN={v['id']} FILE=<reply.md>")
    if state == R.FINISHED and not R.is_on_main(v["status"]):
        print(f"merge it, only when the owner asks (fast-forward only), with: "
              f"make run-merge RUN={v['id']}")
    if state != R.RUNNING:
        after = "" if R.is_on_main(v["status"]) else " (after the merge)"
        print(f"end the run{after} with: make run-end RUN={v['id']}")


# ---------------------------------------------------------------------------
# The watch view (`011`, decision 21)
#
# One reader: every frame is `read_runs()`, the call behind `make runs`, so
# the two views cannot disagree. No Claude call and no token is spent: the
# token count is a script summing the transcript (`_runs_tokens.py`).
#
# AGE FLAGS (`011` gap 2). The age column carries the information; the FLAG
# column says it in words; color only repeats it:
#   running / waiting, older than run_age_limit_minutes  FLAG `over <N>m`, red
#   running, no live process (the reader's MISMATCH)     FLAG `MISMATCH`, red
#   finished, younger than run_recent_minutes            FLAG `new`, bold
#   finished, older                                      no flag, dimmed
#   throttled, its reset time passed (decision 35)       FLAG `limit reset`, bold
#   an ended run (`--all`)                                dimmed
# Color is off when NO_COLOR is set (any non-empty value) or stdout is not a
# terminal.
# ---------------------------------------------------------------------------
WATCH_TITLE_WIDTH = 32
TOKEN_STATES = (R.WAITING, R.FINISHED, R.STOPPED, R.THROTTLED)
_SGR = {"red": "\033[31;1m", "bold": "\033[1m", "dim": "\033[2m"}
_RESET = "\033[0m"
_CLEAR = "\033[H\033[2J"


def use_color(stream=None):
    stream = stream or sys.stdout
    if os.environ.get("NO_COLOR"):
        return False
    return hasattr(stream, "isatty") and stream.isatty()


def age_flag(v, settings):
    """(flag text, style or None) for one readable run's view."""
    state = R.state_of(v["status"])
    age = v["age_seconds"] or 0
    if v["ended"]:
        return "", "dim"
    if v["mismatch"]:
        return "MISMATCH", "red"
    if v["starting"]:
        return "starting", None
    if state in (R.RUNNING, R.WAITING):
        limit = settings["run_age_limit_minutes"]
        if age > limit * 60:
            return f"over {limit}m", "red"
        return "", None
    if state == R.THROTTLED:
        return ("limit reset", "bold") if v["limit_reset"] else ("", None)
    if state == R.FINISHED:
        if age < settings["run_recent_minutes"] * 60:
            return "new", "bold"
        return "", "dim"
    return "", None


def watch_rows(data, settings, tokens=RT.run_tokens):
    """[(cells, style)] for one frame: the header row, then one per run."""
    head = ["REPO", "TASK", "TITLE", "STATE", "MODE", "TURN", "AGE", "TOKENS", "FLAG"]
    rows = [(head, None)]
    for v in data["runs"]:
        if v["status"] is None:
            rows.append(([v["id"], "-", f"(unreadable: {_clip(v['error'], 30)})",
                          "?", "-", "-", "-", "-", "unreadable"], "red"))
            continue
        f = R.list_fields(v["status"])
        tok = tokens(v["status"]) if f["state"] in TOKEN_STATES else None
        flag, style = age_flag(v, settings)
        rows.append(([f["repo"], f["task"], _clip(f["title"], WATCH_TITLE_WIDTH),
                      state_cell(v, f), R.mode_of(v["status"]), str(f["turn"]),
                      RR.format_age(v["age_seconds"]), RT.format_tokens(tok), flag],
                     style))
    return rows


def render_watch(data, settings, color=False, now=None, tokens=RT.run_tokens):
    """One frame of the watch view, as text (no screen-clear code)."""
    now = now or datetime.now(timezone.utc)
    stamp = now.astimezone().strftime("%Y-%m-%d %H:%M:%S")
    lines = [f"runs · every {settings['run_watch_interval_seconds']}s · {stamp} · "
             f"Ctrl-C stops · age limit {settings['run_age_limit_minutes']}m, "
             f"new finished < {settings['run_recent_minutes']}m",
             live_line(data["live_view"])]
    if not data["runs"]:
        lines.append(f"no open runs in {R.RUNS_DIR}")
    else:
        rows = watch_rows(data, settings, tokens)
        widths = [max(len(c[i]) for c, _ in rows) for i in range(len(rows[0][0]))]
        for cells, style in rows:
            text = "  ".join(c.ljust(w) for c, w in zip(cells, widths)).rstrip()
            if color and style:
                text = _SGR[style] + text + _RESET
            lines.append(text)
    hidden = data.get("hidden_ended", 0)
    if hidden:
        lines.append(f"{hidden} ended run(s) hidden")
    return "\n".join(lines) + "\n"


def load_watch_settings():
    """WATCH_CONFIG values from `.workspace/config.yml`. Exits on a bad value."""
    from _status_lib import StatusError, load_config  # PyYAML, only when needed
    try:
        return R.watch_settings(load_config())
    except (StatusError, R.RunStatusError) as e:
        sys.exit(f"runs: {e}")


class _Stop(Exception):
    pass


def _raise_stop(_signum, _frame):
    raise _Stop()


def watch(settings, live=True, include_ended=False, count=None, out=None):
    """Redraw until Ctrl-C (SIGINT) or SIGTERM, or after `count` frames.

    On a terminal each frame clears the screen first. Otherwise frames are
    printed one after another, so a log or a pipe keeps them all. Returns 0."""
    out = out or sys.stdout
    color, tty = use_color(out), hasattr(out, "isatty") and out.isatty()
    # Set the handlers explicitly: a shell starts a background job with
    # SIGINT ignored, and the view must still stop cleanly.
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, _raise_stop)
    n = 0
    try:
        while True:
            frame = render_watch(RR.read_runs(live=live, include_ended=include_ended),
                                 settings, color=color)
            out.write((_CLEAR if tty else ("\n" if n else "")) + frame)
            out.flush()
            n += 1
            if count is not None and n >= count:
                break
            time.sleep(settings["run_watch_interval_seconds"])
    except _Stop:
        pass
    finally:
        for sig in (signal.SIGINT, signal.SIGTERM):
            signal.signal(sig, signal.SIG_DFL)
    if count is None or n < count:
        out.write("watch stopped\n")
    out.flush()
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("list", "show"):
        p = sub.add_parser(name)
        if name == "show":
            p.add_argument("run", metavar="RUN_ID")
        if name == "list":
            p.add_argument("--all", action="store_true", help="include ended runs")
            p.add_argument("--watch", action="store_true",
                           help="redraw every N seconds until Ctrl-C (011)")
            p.add_argument("--interval", type=int, metavar="N",
                           help="seconds between redraws (default: config.yml "
                                "run_watch_interval_seconds, else 10)")
            p.add_argument("--count", type=int, metavar="N",
                           help="stop after N redraws (for scripts and tests)")
        p.add_argument("--json", action="store_true", help="machine-readable output")
        p.add_argument("--no-live", action="store_true", help="skip `claude agents`")
    a = ap.parse_args(argv)
    live = not a.no_live
    if a.cmd == "list" and (a.interval is not None or a.count is not None) \
            and not a.watch:
        ap.error("--interval and --count go with --watch")
    if a.cmd == "list" and a.watch:
        if a.json:
            ap.error("--watch is a terminal view; for JSON use --json without it")
        if a.interval is not None and a.interval < 1:
            ap.error("--interval must be 1 or more")
        if a.count is not None and a.count < 1:
            ap.error("--count must be 1 or more")
        settings = load_watch_settings()
        if a.interval is not None:
            settings["run_watch_interval_seconds"] = a.interval
        return watch(settings, live=live, include_ended=a.all, count=a.count)
    if a.cmd == "list":
        data = RR.read_runs(live=live, include_ended=a.all)
        if a.json:
            sys.stdout.write(RR.to_json(data))
        else:
            print_list(data)
        return 0
    try:
        v = RR.read_run(a.run, live=live)
    except R.RunStatusError as e:
        print(f"runs: {e}", file=sys.stderr)
        return 1
    if a.json:
        sys.stdout.write(RR.to_json(v))
    else:
        print_show(v)
    return 0


if __name__ == "__main__":
    sys.exit(main())
