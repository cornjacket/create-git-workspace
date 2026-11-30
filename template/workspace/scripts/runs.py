#!/usr/bin/env python3
"""List the work-start runs, or show one run (`dispatch` 004).

    runs.py list [--all] [--json] [--no-live]   make runs    ARGS="--all --json"
    runs.py show <run-id> [--json] [--no-live]   make run-status RUN=<id>

`list` prints one line per run directory under `.workspace/runs/`: run ID,
repo, task, title, state, turn, age since `updated_at`, and the live PID.
Runs whose process has exited are listed too; the record is `status.json`,
not `claude agents` (decision 14). ENDED runs (`make run-end`, decision 24)
are hidden, with a count, unless `--all` is given; then their STATE reads
`<state>/ended`.

`show` prints one run's whole record, the live view, the last turn's
`result` text when the run is `waiting` or `finished` (a waiting run's text
holds its question), and the paths of every turn file.

`--json` prints the reader's output (`_runs_reader.to_json`) instead of a
table. `011` reads that, not the table. `--no-live` skips `claude agents`.

Read-only: neither form writes anything. A `running` record with no live
process is shown as a MISMATCH and left as it is. Exit code: 0, or 1 for a
bad run ID or a run with no directory.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
import _runs_reader as RR  # noqa: E402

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
    return f"{f['state']}/ended" if v["ended"] else f["state"]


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
    if state in (R.WAITING, R.FINISHED):
        rf = R.result_file_of(v["status"])
        label = "question (the last turn's result)" if state == R.WAITING \
            else "the last turn's result"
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
    if state == R.FINISHED and not R.is_on_main(v["status"]):
        print(f"merge it, only when the owner asks (fast-forward only), with: "
              f"make run-merge RUN={v['id']}")
    if state != R.RUNNING:
        after = "" if R.is_on_main(v["status"]) else " (after the merge)"
        print(f"end the run{after} with: make run-end RUN={v['id']}")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("list", "show"):
        p = sub.add_parser(name)
        if name == "show":
            p.add_argument("run", metavar="RUN_ID")
        if name == "list":
            p.add_argument("--all", action="store_true", help="include ended runs")
        p.add_argument("--json", action="store_true", help="machine-readable output")
        p.add_argument("--no-live", action="store_true", help="skip `claude agents`")
    a = ap.parse_args(argv)
    live = not a.no_live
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
