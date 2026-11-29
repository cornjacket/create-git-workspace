#!/usr/bin/env python3
"""The run's `Stop` hook: mark each turn end, and set `waiting` or `finished`.

    stop-hook.py --run-dir <absolute run directory>   < hook input JSON

`dispatch` 003. The launch writes this command into the run's `settings.json`
(`_runs_lib.stop_hook_settings`), and every turn passes that file with
`--settings`. Claude Code runs it when the child stops at the end of a turn,
under `-p` and under `-p -r`. Hooks from `--settings` merge with the child
repo's own hooks (2.1.332), so the child's hooks still run.

What it does:

  1. Reads the hook input from stdin. It uses `session_id`,
     `last_assistant_message` and, if that field is missing,
     `transcript_path` (the last assistant text in the transcript).
  2. Finds the report block in that text: the last heading that holds the
     word "report", then the first `Status:` line under it, for example
     `- **Status:** done`.
  3. Picks the state by decision 17 (`_runs_lib.report_state`): `done` gives
     `finished`; `blocked`, `needs-decision`, any other value, or no block
     gives `waiting`.
  4. Writes it through `_runs_lib.turn_ended`, which also writes the turn-end
     mark (`hook_turn`, `hook_at`) and `updated_at`. It writes nothing if the
     session is not the run's, or if no turn is live.

THE TURN SCRIPT OWNS THE EXIT. This hook fires before the `claude` process
exits, and not at all on a crash. `run-turn.py` then writes the exit record:
it keeps the state this hook set on a clean exit, and sets `stopped` on a
non-zero exit or a missing result (decision 16), whatever the hook set.

IT NEVER BLOCKS THE CHILD. It always exits 0 and prints nothing on stdout, so
Claude Code never reads a decision from it. Problems (bad input, a bad
record, a wrong session) go to `<run>/hook.log`, and to stderr if the run
directory is unknown.

Stdlib only, like `_runs_lib.py`. No status.json field is named here.
"""
import json
import os
import re
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402

_HEADING_RE = re.compile(r"^\s{0,3}#{1,6}\s+(.*)$")
_REPORT_RE = re.compile(r"\breport\b", re.IGNORECASE)
_STATUS_RE = re.compile(
    r"^\s*(?:[-*+]\s+)?(?:\*\*|__)?\s*Status\s*:?\s*(?:\*\*|__)?\s*:?\s*(.*)$",
    re.IGNORECASE)


def report_status(text):
    """The `Status:` value of the last report block in `text`, or None.

    The value is returned only if it is exactly one of REPORT_STATUSES after
    markup is stripped. The template line `done | blocked | needs-decision`
    is not a status, so it gives None."""
    if not isinstance(text, str):
        return None
    lines = text.splitlines()
    starts = [i for i, ln in enumerate(lines)
              if (m := _HEADING_RE.match(ln)) and _REPORT_RE.search(m.group(1))]
    if not starts:
        return None
    for ln in lines[starts[-1] + 1:]:
        if _HEADING_RE.match(ln):
            break
        m = _STATUS_RE.match(ln)
        if m:
            value = m.group(1).strip().strip("*_`").strip().lower()
            return value if value in R.REPORT_STATUSES else None
    return None


def last_assistant_text(transcript_path):
    """The text of the last assistant message in a transcript JSONL, or None."""
    last = None
    with open(transcript_path) as fh:
        for line in fh:
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if not isinstance(entry, dict) or entry.get("type") != "assistant":
                continue
            content = (entry.get("message") or {}).get("content")
            if isinstance(content, str):
                parts = [content]
            elif isinstance(content, list):
                parts = [c.get("text", "") for c in content
                         if isinstance(c, dict) and c.get("type") == "text"]
            else:
                parts = []
            if any(parts):
                last = "\n".join(parts)
    return last


def message_of(hook_input, log):
    """The final assistant text this turn ended on, or None."""
    text = hook_input.get("last_assistant_message")
    if isinstance(text, str):
        return text
    path = hook_input.get("transcript_path")
    if isinstance(path, str) and path:
        try:
            return last_assistant_text(path)
        except OSError as e:
            log(f"cannot read the transcript {path}: {e}")
            return None
    log("hook input has no last_assistant_message and no transcript_path")
    return None


def run(argv, stdin_text):
    """Do the hook's work. Returns nothing; every problem is logged."""
    rdir = None
    if len(argv) == 2 and argv[0] == "--run-dir" and argv[1]:
        rdir = Path(argv[1])
    if rdir is None or not rdir.is_dir():
        print(f"stop-hook: usage: stop-hook.py --run-dir <dir>; got {argv!r}",
              file=sys.stderr)
        return

    def log(message):
        R.hook_log(rdir, f"stop-hook: {message}")

    try:
        hook_input = json.loads(stdin_text)
    except ValueError as e:
        log(f"hook input is not JSON: {e}")
        return
    if not isinstance(hook_input, dict):
        log(f"hook input is not a JSON object: {type(hook_input).__name__}")
        return
    session_id = hook_input.get("session_id")
    if not isinstance(session_id, str) or not session_id:
        log("hook input has no session_id")
        return

    status = report_status(message_of(hook_input, log))
    try:
        R.turn_ended(rdir, session_id, R.report_state(status))
    except R.HookSkipped as e:
        log(f"status.json not changed: {e}")
    except (R.RunStatusError, OSError) as e:
        log(f"cannot write status.json: {e}")


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    try:
        try:
            stdin_text = sys.stdin.read()
        except (OSError, ValueError):
            stdin_text = ""
        run(argv, stdin_text)
    except Exception as e:  # noqa: BLE001 — the hook must never fail the child
        print(f"stop-hook: unexpected error: {e!r}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
