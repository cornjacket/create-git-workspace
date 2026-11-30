"""A run's token count, summed from its session transcript (`dispatch` 011 gap 4).

    run_tokens(status)   {"in": n, "out": n, "files": n} or None
    format_tokens(t)     `412k/3.1k`, `-` for None

A script reads the transcript, so the count costs no tokens. The watch view
(`make runs ARGS=--watch`) calls it for `waiting`, `finished` and `stopped`
runs only: a `running` run's transcript is still being written.

WHERE THE TRANSCRIPT IS. Claude Code writes a session to
`<config>/projects/<encoded-cwd>/<session_id>.jsonl`, and the turns of its
subagents to `<config>/projects/<encoded-cwd>/<session_id>/subagents/*.jsonl`.
`<config>` is `$CLAUDE_CONFIG_DIR`, else `~/.claude`. The session ID is a
UUID the leader chose (decision 15), so this module looks it up in every
project folder and does not re-encode the run's folder path: a symlinked
path (`/tmp` -> `/private/tmp`) encodes differently from the path on record.

THE FORMAT (checked on 2.1.332, 2026-11-30; an internal file, not a
documented interface). One line per JSON record. An API response is an
`assistant` record whose `message` has `id` and `usage`. Claude Code writes
ONE RECORD PER CONTENT BLOCK, and each repeats the same `message.id` and the
same `usage`, so a plain sum counts a response two or three times. This sum
counts each `message.id` once.

THE COUNT. `in` is `input_tokens + cache_creation_input_tokens +
cache_read_input_tokens`; `out` is `output_tokens`. This is the split
`cadence` `30` names for its per-run cost ("input, output and cache
tokens"). Cache reads are most of `in` in a long session.

SAFE BY CONSTRUCTION. Read-only. A line that is not JSON (a half-written
last line), or a record without the fields, is skipped. An unreadable file
gives None for the whole run, never a partial count. Results are cached by
(path, size, mtime), so a redraw re-reads only a file that changed.

Stdlib only.
"""
import json
import os
from pathlib import Path

import _runs_lib as R

_CACHE = {}  # path -> ((size, mtime_ns), {"in", "out"} or None)


def projects_dir():
    """`$CLAUDE_CONFIG_DIR/projects`, else `~/.claude/projects`."""
    base = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(
        os.path.expanduser("~"), ".claude")
    return Path(base) / "projects"


def transcripts(session_id, root=None):
    """Every transcript file of one session: the main file and its subagents'."""
    root = Path(root or projects_dir())
    if not root.is_dir():
        return []
    out = sorted(root.glob(f"*/{session_id}.jsonl"))
    out += sorted(root.glob(f"*/{session_id}/subagents/*.jsonl"))
    return out


def _usage_by_message(path):
    """{message id: usage dict} for one transcript file. Raises OSError."""
    seen = {}
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            try:
                rec = json.loads(line)
            except ValueError:
                continue
            msg = rec.get("message") if isinstance(rec, dict) else None
            if rec.get("type") != "assistant" or not isinstance(msg, dict):
                continue
            usage = msg.get("usage")
            if not isinstance(usage, dict):
                continue
            key = msg.get("id") or rec.get("requestId") or rec.get("uuid")
            seen.setdefault(key, usage)
    return seen


def _n(usage, key):
    v = usage.get(key)
    return v if isinstance(v, int) and not isinstance(v, bool) else 0


def file_tokens(path):
    """{"in", "out"} for one transcript file, or None if it cannot be read."""
    try:
        st = os.stat(path)
    except OSError:
        return None
    stamp = (st.st_size, st.st_mtime_ns)
    hit = _CACHE.get(str(path))
    if hit and hit[0] == stamp:
        return hit[1]
    try:
        by_msg = _usage_by_message(path)
    except OSError:
        result = None
    else:
        result = {"in": 0, "out": 0}
        for u in by_msg.values():
            result["in"] += (_n(u, "input_tokens") + _n(u, "cache_creation_input_tokens")
                             + _n(u, "cache_read_input_tokens"))
            result["out"] += _n(u, "output_tokens")
    _CACHE[str(path)] = (stamp, result)
    return result


def run_tokens(status, root=None):
    """{"in", "out", "files"} summed over the run's transcripts, or None.

    None when no transcript is found or one cannot be read."""
    _name, session_id = R.live_keys(status)
    files = transcripts(session_id, root)
    if not files:
        return None
    total = {"in": 0, "out": 0, "files": len(files)}
    for p in files:
        t = file_tokens(p)
        if t is None:
            return None
        total["in"] += t["in"]
        total["out"] += t["out"]
    return total


def _short(n):
    if n < 1000:
        return str(n)
    if n < 1_000_000:
        return f"{n / 1000:.1f}k" if n < 10_000 else f"{n // 1000}k"
    return f"{n / 1_000_000:.1f}M"


def format_tokens(t):
    """`in/out`, for example `412k/3.1k`; `-` for None."""
    return "-" if t is None else f"{_short(t['in'])}/{_short(t['out'])}"
