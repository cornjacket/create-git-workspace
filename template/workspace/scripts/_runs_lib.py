"""The run directory and its `status.json` record — the one place the schema lives.

A RUN is one background child session the leader starts on one task in one
child repo (`dispatch`). Each run gets a directory:

    .workspace/runs/<YYYY-MM-DD>-<repo>-<task>/
        status.json            the record (schema below)
        settings.json          the run's --settings file         (launch, 002)
        turns/<n>.prompt.md    the prompt for turn n              (launch, reply)
        turns/<n>.json         stdout of `claude -p --output-format json`
        turns/<n>.stderr       stderr of turn n

The directory is MACHINE-LOCAL, like `.workspace/state/routine-check.json`: the
template `.gitignore` re-ignores `/.workspace/runs/`, nothing commits it, and
setup.sh / update.sh never touch it. A PID and a worktree path are only true on
the machine that started the run.

WHY THE RECORD IS A FILE AND NOT `claude agents`. `claude agents --json` lists a
live `-p` run, but the entry is gone once the process exits. The exit code and
the result are exactly what the leader needs after that moment, so the run
directory keeps them. `claude agents` is a live view only; no field below comes
only from it. Nothing in this module calls `claude`.

THE SCHEMA IS DEFINED HERE ONLY. The launch, the turn script and the status
verbs import FIELDS, STATES and the helpers below; none of them restates a field
name. Add a field here, bump SCHEMA_VERSION if a reader could misread an old
file, and update the plan's table that cites this module.

Every write is atomic: a temporary file in the run directory, then
os.replace(), so a reader never sees a half-written file. Each writer reads,
updates, and writes the whole record. The launch writes it once; after that
the turn script is the only writer of a turn's record, at its start and at its
exit (plan decision 22). There is no `Stop` hook.

THE OPEN WORK-START WORKTREES ARE LISTED HERE TOO (`dispatch` decision 20):

    .workspace/runs/worktrees.json   one entry per open work-start worktree

`add-worktree.py` adds an entry and `remove-worktree.py` drops it. `status.py`
and `guard.sh` read it; nothing that reads the committed `repos.yml`
(bootstrap, the rollup, the routine gate, `sources`, the README roster) does.
It is a second file, not the run's `status.json`, for three reasons:

  * `make add-worktree` can make a worktree with no run, so no status.json;
  * a run's record outlives its worktree (decision 24). `ended_at` says the
    run ended, but a worktree can also go without a run ending;
  * the worktree exists before the launch writes status.json.

An entry holds what a reader needs to treat it like a `type: worktree` entry
(WORKTREE_FIELDS), plus the run ID that made it, if any. It does not copy the
run's other fields; follow `run` to its status.json for those.

Stdlib only, so the turn script runs without the workspace's PyYAML.
"""
import contextlib
import fcntl
import json
import os
import re
import tempfile
from datetime import date as _date
from datetime import datetime, timedelta, timezone
from pathlib import Path

# .workspace/scripts/_runs_lib.py -> .workspace -> the workspace root.
WORKSPACE_DIR = Path(__file__).resolve().parent.parent
RUNS_DIR = WORKSPACE_DIR / "runs"

STATUS_FILE = "status.json"
SETTINGS_FILE = "settings.json"
TURNS_DIR = "turns"

# Versions:
#   1  the launch schema (`001`).
#   2  the Stop hook's `hook_turn` / `hook_at`. Withdrawn by plan decision 22
#      before any workspace ran it. Never reused, so a stray v2 file is an
#      error, not a misread.
#   3  adds `ended_at` (`005`, decision 24). A v1 record is read as v3 with
#      `ended_at: null` (`_upgrade`); the next write stores it as v3. An older
#      reader refuses a v3 file rather than show an ended run as open.
#   4  adds `mode` (decision 26): `main` for a run in the repo's main
#      checkout, `branch` for a run on its own branch and worktree. Every
#      run before v4 was a branch run, so a v1 or v3 record reads as v4 with
#      `mode: branch` (and a v1 record with `ended_at: null`). An older
#      reader refuses a v4 file rather than treat a main checkout as a
#      worktree it may remove.
#   5  adds `turn_pid` (decision 32): the turn script's own PID, so
#      `run-stop --kill` can find the run's processes by PID. A v1, v3 or v4
#      record reads as v5 with `turn_pid: null` (and the v3/v4 defaults
#      above). An older reader refuses a v5 file.
#   6  adds the `throttled` state and `throttled_until` (`014`, decision
#      35). A v1, v3, v4 or v5 record reads as v6 with `throttled_until:
#      null` (and the defaults above). An older reader refuses a v6 file
#      rather than fail on a state it does not know.
SCHEMA_VERSION = 6
_UPGRADABLE = (1, 3, 4, 5)

# The run states. `001` reserves the names; the writers set them.
#   running    a turn process is live.
#   waiting    the last turn exited cleanly and the child is not done.
#   finished   the last turn exited cleanly and the child reported `done`.
#   stopped    the last turn exited non-zero, or left no JSON result.
#   throttled  the last turn ended because the Claude subscription's usage
#              limit was reached (decision 35). `throttled_until` holds the
#              reset time when the message gave one. A reply continues it.
# The waiting/finished rule (plan decision 17) is `report_state` below; the
# turn script applies it at each clean exit (`exit_state`, decision 22).
RUNNING, WAITING, FINISHED, STOPPED = "running", "waiting", "finished", "stopped"
THROTTLED = "throttled"
STATES = (RUNNING, WAITING, FINISHED, STOPPED, THROTTLED)

# Where a run works (decisions 26, 27).
#   main    the repo's main checkout. No worktree, no local-list entry.
#           Opt-in with `start-work --main`, for tiny edits. `worktree` holds
#           the main checkout's path, and `branch` the default branch it was
#           on at launch.
#   branch  its own `work/<task>` branch in a short-lived worktree (decisions
#           18-20). The default (decision 27).
MODE_MAIN, MODE_BRANCH = "main", "branch"
MODES = (MODE_MAIN, MODE_BRANCH)

# Every status.json field, in file order: (name, allowed types, nullable).
# "Set" is when the plan says the field is written; it is documentation, not
# enforced here.
_STR, _INT = (str,), (int,)
FIELDS = (
    # name           types  nullable  set
    ("schema",       _INT,  False),   # at launch: SCHEMA_VERSION
    ("repo",         _STR,  False),   # at launch: target repo name in repos.yml
    ("task",         _STR,  False),   # at launch: task ID in the repo's task system
    ("title",        _STR,  False),   # at launch: the task title, once
    ("worktree",     _STR,  False),   # at launch: absolute worktree path (main: the main checkout)
    ("branch",       _STR,  False),   # at launch: branch name (main: the default branch)
    ("session_id",   _STR,  False),   # at launch, before turn 1: the --session-id UUID
    ("name",         _STR,  False),   # at launch: child:<repo>:<task>, the -n value
    ("state",        _STR,  False),   # every write: one of STATES
    ("turn",         _INT,  False),   # every turn: number of the current or last turn
    ("pid",          _INT,  True),    # turn start; null at exit
    ("exit_code",    _INT,  True),    # turn exit; null while a turn runs
    ("result_file",  _STR,  True),    # turn exit: turns/<n>.json of the last turn
    ("started_at",   _STR,  False),   # at launch: ISO 8601
    ("updated_at",   _STR,  False),   # every write: ISO 8601
    ("ended_at",     _STR,  True),    # run end (`005`): ISO 8601; null while open
    ("mode",         _STR,  False),   # at launch: one of MODES (decision 26)
    ("turn_pid",     _INT,  True),    # turn start: the turn script's PID; null at exit
    ("throttled_until", _STR, True),  # turn exit: ISO 8601 limit reset when throttled; else null
)
FIELD_NAMES = tuple(f[0] for f in FIELDS)

# Repo names and task IDs become one path component and one `-n` name segment.
_PART_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")


class RunStatusError(ValueError):
    """A status.json that does not match the schema, or a bad run name part."""


def now_iso():
    """The current UTC time as ISO 8601, to the second."""
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def _check_part(kind, value):
    if not isinstance(value, str) or not _PART_RE.match(value):
        raise RunStatusError(
            f"invalid {kind} {value!r}: use letters, digits, '.', '_', '-', "
            f"and start with a letter or digit"
        )
    return value


def run_id(repo, task, day=None):
    """`<YYYY-MM-DD>-<repo>-<task>`, the run directory's name.

    The same shape as the leader's brief files (.workspace/leader/briefs/)."""
    day = day or _date.today()
    return f"{day.isoformat()}-{_check_part('repo', repo)}-{_check_part('task', task)}"


def run_dir(rid, runs_dir=None):
    """The run directory for run ID `rid`. Does not create it."""
    if not isinstance(rid, str) or "/" in rid or rid.startswith(".") or not rid:
        raise RunStatusError(f"invalid run ID {rid!r}")
    return Path(runs_dir or RUNS_DIR) / rid


def child_name(repo, task):
    """`child:<repo>:<task>` — the `-n` value and the `claude agents` filter."""
    return f"child:{_check_part('repo', repo)}:{_check_part('task', task)}"


def result_file(turn):
    """`turns/<n>.json`, relative to the run directory."""
    return f"{TURNS_DIR}/{int(turn)}.json"


def prompt_file(turn):
    """`turns/<n>.prompt.md`, relative to the run directory."""
    return f"{TURNS_DIR}/{int(turn)}.prompt.md"


def stderr_file(turn):
    """`turns/<n>.stderr`, relative to the run directory."""
    return f"{TURNS_DIR}/{int(turn)}.stderr"


def new_status(*, repo, task, title, worktree, branch, session_id, turn=1,
               state=RUNNING, pid=None, mode=MODE_BRANCH):
    """A complete launch-time record. The launch writes it before turn 1 ends."""
    t = now_iso()
    return {
        "schema": SCHEMA_VERSION,
        "repo": repo,
        "task": task,
        "title": title,
        "worktree": worktree,
        "branch": branch,
        "session_id": session_id,
        "name": child_name(repo, task),
        "state": state,
        "turn": turn,
        "pid": pid,
        "exit_code": None,
        "result_file": None,
        "started_at": t,
        "updated_at": t,
        "ended_at": None,
        "mode": mode,
        "turn_pid": None,
        "throttled_until": None,
    }


def validate(status):
    """Raise RunStatusError unless `status` has exactly the schema's fields."""
    if not isinstance(status, dict):
        raise RunStatusError(f"status must be a JSON object, got {type(status).__name__}")
    missing = [n for n in FIELD_NAMES if n not in status]
    extra = sorted(set(status) - set(FIELD_NAMES))
    if missing or extra:
        raise RunStatusError(f"status.json fields: missing {missing}, unknown {extra}")
    for name, types, nullable in FIELDS:
        v = status[name]
        if v is None and nullable:
            continue
        # bool is an int subclass; a `true` turn number is a bug, not a 1.
        if isinstance(v, bool) or not isinstance(v, types):
            raise RunStatusError(f"status.json field {name!r} has bad value {v!r}")
    if status["schema"] != SCHEMA_VERSION:
        raise RunStatusError(
            f"status.json schema {status['schema']} is not {SCHEMA_VERSION}"
        )
    if status["state"] not in STATES:
        raise RunStatusError(
            f"status.json state {status['state']!r} is not one of {', '.join(STATES)}"
        )
    if status["mode"] not in MODES:
        raise RunStatusError(
            f"status.json mode {status['mode']!r} is not one of {', '.join(MODES)}"
        )
    return status


def write_status(rdir, status):
    """Validate, stamp `updated_at`, and write `<rdir>/status.json` atomically.

    The temporary file is unique per writer and sits in the run directory, so
    os.replace() stays on one filesystem and two writers never share a temp
    file. Returns the path written."""
    status = dict(status, updated_at=now_iso())
    validate(status)
    body = json.dumps({n: status[n] for n in FIELD_NAMES}, indent=2) + "\n"
    return write_atomic(rdir, STATUS_FILE, body)


def write_atomic(rdir, name, body):
    """Write text `body` to `<rdir>/<name>` atomically; create folders as needed.

    `name` may hold a subfolder (`turns/1.prompt.md`). The temporary file is
    `.<stem>.*.tmp` in the target's own folder, so os.replace() stays on one
    filesystem. Every file the run directory's writers make whole is written
    this way. Returns the path written."""
    rdir = Path(rdir)
    folder = (rdir / name).parent
    folder.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=f".{Path(name).stem}.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w") as fh:
            fh.write(body)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, rdir / name)
    except BaseException:
        try:
            os.unlink(tmp)
        except FileNotFoundError:
            pass
        raise
    return rdir / name


# ---------------------------------------------------------------------------
# The turn writers. The turn script (`run-turn.py`) calls these, so the field
# names stay in this module. Each reads the whole record, updates its fields,
# and writes it back atomically.
# ---------------------------------------------------------------------------
def turn_launch(status):
    """(worktree, session_id, name): what a turn needs to start `claude -p`."""
    validate(status)
    return status["worktree"], status["session_id"], status["name"]


def state_of(status):
    """The record's state, one of STATES."""
    return validate(status)["state"]


# ---------------------------------------------------------------------------
# Read accessors for the status verbs (`004`: runs.py, run-reply.py) and the
# dashboard that reuses them (`011`). They name the fields so the readers do
# not.
# ---------------------------------------------------------------------------
# The record fields `make runs` shows per run, in column order. `state`,
# `turn` and the age (from `updated_at`) are among them or derived below.
LIST_FIELDS = ("repo", "task", "title", "state", "turn")


def list_fields(status):
    """{field: value} for LIST_FIELDS, from a valid record."""
    validate(status)
    return {n: status[n] for n in LIST_FIELDS}


def turn_of(status):
    """The number of the current or last turn."""
    return validate(status)["turn"]


def pid_of(status):
    """The PID of the live turn's `claude` process, or None."""
    return validate(status)["pid"]


def exit_code_of(status):
    """The last turn's exit code, or None while a turn runs or if unknown."""
    return validate(status)["exit_code"]


def turn_pid_of(status):
    """The PID of the live turn's turn script (`run-turn.py`), or None.

    None also for a record written before schema 5 (decision 32)."""
    return validate(status)["turn_pid"]


def throttled_until_of(status):
    """The usage limit's reset as an aware datetime, or None.

    None for a run that is not `throttled`, and for a throttled run whose
    limit message gave no reset time that could be read (decision 35)."""
    v = validate(status)["throttled_until"]
    return datetime.fromisoformat(v) if v is not None else None


def live_keys(status):
    """(name, session_id): what matches a run to a `claude agents` entry."""
    validate(status)
    return status["name"], status["session_id"]


def updated_at_of(status):
    """`updated_at` as an aware datetime."""
    return datetime.fromisoformat(validate(status)["updated_at"])


def result_file_of(status):
    """`turns/<n>.json` of the last exited turn, or None while one runs."""
    return validate(status)["result_file"]


def ended_at_of(status):
    """`ended_at` as an aware datetime, or None for an open run."""
    v = validate(status)["ended_at"]
    return datetime.fromisoformat(v) if v is not None else None


def is_ended(status):
    """True once the run has ended (`005`, decision 24)."""
    return ended_at_of(status) is not None


def branch_of(status):
    """The run's branch. Ending a branch run keeps it (decision 19). For an
    on-main run, the default branch it worked on."""
    return validate(status)["branch"]


def mode_of(status):
    """`main` or `branch` (decision 26)."""
    return validate(status)["mode"]


def is_on_main(status):
    """True for a run in the repo's main checkout (decision 26)."""
    return mode_of(status) == MODE_MAIN


def open_main_runs(repo, runs_dir=None):
    """(open on-main run IDs of `repo`, unreadable run folders that may be one).

    Decision 26 allows at most one open on-main run per repo. The launch calls
    this under `start_locked`. A folder whose `status.json` cannot be read is
    returned in the second list if its name could belong to `repo`
    (`<YYYY-MM-DD>-<repo>-<task>`), so the caller can refuse rather than miss
    an open run."""
    folder = Path(runs_dir or RUNS_DIR)
    hits, unreadable = [], []
    if not folder.is_dir():
        return hits, unreadable
    prefix = f"{_check_part('repo', repo)}-"
    for d in sorted(folder.iterdir()):
        if not d.is_dir() or d.name.startswith("."):
            continue
        try:
            status = read_status(d)
        except FileNotFoundError:
            continue
        except (RunStatusError, OSError, ValueError):
            if d.name[11:].startswith(prefix):
                unreadable.append(d.name)
            continue
        if status["repo"] == repo and status["mode"] == MODE_MAIN \
                and status["ended_at"] is None:
            hits.append(d.name)
    return hits, unreadable


# ---------------------------------------------------------------------------
# The end of a run (`005`, decision 24). `ended` is a FIELD, not a state:
# `011` gap 1 fixes the state names at running/waiting/finished/stopped, and
# `state` keeps saying how the last turn ended. An ended run is never
# `running`: the end verb refuses one.
# ---------------------------------------------------------------------------
# How long an ended run's folder is kept before `make runs-clean` may delete
# it. The workspace's `config.yml` can set RETENTION_CONFIG_KEY; this is the
# default when it does not.
RETENTION_DAYS_DEFAULT = 30
RETENTION_CONFIG_KEY = "run_retention_days"

# The watch view (`011`, `make runs ARGS=--watch`). Each is a whole number the
# workspace's `config.yml` can set under its key; the default applies when it
# does not. (config key, default, smallest allowed value):
#   run_watch_interval_seconds  seconds between two redraws
#   run_age_limit_minutes       a `running` or `waiting` run older than this
#                               is flagged (`011` gap 2; it replaces a
#                               `stale` state)
#   run_recent_minutes          a `finished` run younger than this stands
#                               out; an older one is dimmed
WATCH_CONFIG = (
    ("run_watch_interval_seconds", 10, 1),
    ("run_age_limit_minutes", 60, 1),
    ("run_recent_minutes", 120, 0),
)


# The push alert (`011`, decision 29; `make runs-alert-install`). Same shape as
# WATCH_CONFIG. The alert also reads `run_age_limit_minutes` from WATCH_CONFIG.
#   run_alert_interval_seconds  the launchd job's StartInterval; install reads
#                               it, so a change needs a reinstall
ALERT_CONFIG = (
    ("run_alert_interval_seconds", 180, 10),
)


# The limit on open runs (`010`, decision 33). Same shape as WATCH_CONFIG.
#   run_max_open  how many runs may be open at once, across all repos. An
#                 open run is one with `ended_at` null, whatever its state.
#                 At the limit, `start-work` refuses. No queue, no override.
LIMIT_CONFIG = (
    ("run_max_open", 2, 1),
)
UNREADABLE = "unreadable"


def open_runs(runs_dir=None):
    """[(run ID, state)] of every open run, all repos, oldest first.

    A run is open until it ends (`ended_at` set), in any state (decision 33).
    A folder whose `status.json` cannot be read is listed with the state
    UNREADABLE: nothing says it ended, so it counts (as in decision 26). A
    folder with no `status.json` yet is skipped: the launch writes it under
    `start_locked`, so a caller holding that lock sees only a failed launch
    there."""
    folder = Path(runs_dir or RUNS_DIR)
    out = []
    if not folder.is_dir():
        return out
    for d in sorted(folder.iterdir()):
        if not d.is_dir() or d.name.startswith("."):
            continue
        try:
            status = read_status(d)
        except FileNotFoundError:
            continue
        except (RunStatusError, OSError, ValueError):
            out.append((d.name, UNREADABLE))
            continue
        if status["ended_at"] is None:
            out.append((d.name, status["state"]))
    return out


def watch_settings(cfg, table=WATCH_CONFIG):
    """{key: value} for WATCH_CONFIG (or another such `table`), from a parsed
    `config.yml` dict.

    A missing key takes its default. Raises RunStatusError for a value that is
    not a whole number at or above its minimum."""
    out = {}
    for key, default, least in table:
        v = cfg.get(key, default) if isinstance(cfg, dict) else default
        if isinstance(v, bool) or not isinstance(v, int) or v < least:
            raise RunStatusError(f"{key} in config.yml must be a whole number, "
                                 f"{least} or more; got {v!r}")
        out[key] = v
    return out


def mark_ended(rdir):
    """Set `ended_at` to now. Refuses a `running` record. Returns the record."""
    status = read_status(rdir)
    if status["state"] == RUNNING:
        raise RunStatusError("a running run cannot be marked ended")
    status.update(ended_at=now_iso())
    write_status(rdir, status)
    return status


def mark_stopped(rdir):
    """Clear a stuck run: `running` -> `stopped`, `pid: null` (decision 16).

    For a record whose turn script died without its exit write (`004`'s
    mismatch). The exit code is not known, so `exit_code` stays null, and
    there is no result file to name. The caller checks that no process of
    the run is alive first; this function kills nothing. Returns the record."""
    status = read_status(rdir)
    if status["state"] != RUNNING:
        raise RunStatusError(f"the run is {status['state']}, not running")
    status.update(state=STOPPED, pid=None, turn_pid=None, throttled_until=None)
    write_status(rdir, status)
    return status


def mark_killed(rdir):
    """Record that `run-stop --kill` stopped the run (decision 32).

    Sets `stopped`, `pid: null`, `turn_pid: null`, whatever the turn script
    wrote at its exit. `exit_code` and `result_file` stay as they are: the
    turn script records them if it lived to see claude exit; if it was
    killed too, they stay null. The caller kills first; this function kills
    nothing. Returns the record."""
    status = read_status(rdir)
    status.update(state=STOPPED, pid=None, turn_pid=None, throttled_until=None)
    write_status(rdir, status)
    return status


# The report block's `Status:` values (plan decision 17).
REPORT_DONE, REPORT_BLOCKED, REPORT_NEEDS_DECISION = "done", "blocked", "needs-decision"
REPORT_STATUSES = (REPORT_DONE, REPORT_BLOCKED, REPORT_NEEDS_DECISION)

_HEADING_RE = re.compile(r"^\s{0,3}#{1,6}\s+(.*)$")
_REPORT_RE = re.compile(r"\breport\b", re.IGNORECASE)
_STATUS_RE = re.compile(
    r"^\s*(?:[-*+]\s+)?(?:\*\*|__)?\s*Status\s*:?\s*(?:\*\*|__)?\s*:?\s*(.*)$",
    re.IGNORECASE)


def report_status(text):
    """The `Status:` value of the last report block in `text`, or None.

    The report block is the last heading that holds the word "report"; its
    status is the first `Status:` line under it, before the next heading, for
    example `- **Status:** done`. The value is returned only if it is exactly
    one of REPORT_STATUSES once markup is stripped. The unfilled template line
    `done | blocked | needs-decision` is not a status, so it gives None."""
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
            return value if value in REPORT_STATUSES else None
    return None


def report_state(word):
    """Decision 17: the state a clean turn end gives, from the report block.

    `done` gives FINISHED. `blocked`, `needs-decision`, no report block
    (None), or any other value gives WAITING. So a run is FINISHED only when
    the child says `done`."""
    return FINISHED if word == REPORT_DONE else WAITING


def read_result(path):
    """(json_ok, text) for a turn's `claude -p --output-format json` file.

    `json_ok` is True if the file holds one non-empty JSON value (decision
    16). `text` is that value's `result` string — the child's final message —
    or None if it is not a JSON object with a string `result`. A file that
    is JSON but has no `result` text is a clean turn with no report block."""
    try:
        raw = Path(path).read_text()
    except OSError:
        return False, None
    if not raw.strip():
        return False, None
    try:
        data = json.loads(raw)
    except ValueError:
        return False, None
    text = data.get("result") if isinstance(data, dict) else None
    return True, text if isinstance(text, str) else None


# ---------------------------------------------------------------------------
# The usage limit (`014`, decision 35). What `claude -p --output-format json`
# prints when the Claude subscription's usage limit ends a turn, read from
# Claude Code 2.1.332's own code (decision 35 quotes it):
#
#   * The turn's last message is a synthetic API-error message. The result is
#     then `subtype: "success"` with `is_error: true`, `api_error_status`
#     (the HTTP status, 429), and the message text as `result`. The process
#     exits 1 (`last_turn_failed`).
#   * The text is `You've hit your <limit>` plus ` · resets <time>` when the
#     reset is known, for example `You've hit your 5-hour limit · resets 5pm
#     (America/Los_Angeles)`. More `· ...` parts may follow.
#   * When the text starts with one of the CLI's usage-limit openings, the
#     result also carries `api_error: "usage_limit_reached"`.
#
# A turn is THROTTLED if `api_error` is `usage_limit_reached`, or, should that
# field ever be left out, if `is_error` is true, `api_error_status` is 429,
# and the `result` text starts with LIMIT_TEXT_PREFIXES. Nothing else counts:
# an overloaded API, an expired login or a crash stay `stopped` or `waiting`.
# ---------------------------------------------------------------------------
LIMIT_API_ERROR = "usage_limit_reached"
LIMIT_HTTP_STATUS = 429
LIMIT_TEXT_PREFIXES = ("You've hit your ", "You've reached your ")

# `resets <time> (<zone>)`. The CLI writes the time as `5pm` or `5:30pm` when
# the reset is within 24 hours, else as `Dec 3, 5pm`, with the year added
# when it is not the current one (`Jan 2, 2027, 5pm`). The zone is an IANA
# name (`America/Los_Angeles`, `UTC`).
_RESET_RE = re.compile(
    r"\bresets (?:(?P<mon>[A-Z][a-z]{2}) (?P<day>\d{1,2}), (?:(?P<year>\d{4}), )?)?"
    r"(?P<hour>\d{1,2})(?::(?P<minute>\d{2}))?(?P<ampm>am|pm) \((?P<zone>[A-Za-z0-9_+\-/]+)\)")
_MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun",
           "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")


def read_turn_json(path):
    """The parsed JSON object of a turn's result file, or None."""
    try:
        data = json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def is_usage_limit(data):
    """True if a turn's parsed result (`read_turn_json`) says the usage limit
    ended the turn (decision 35; see the block above)."""
    if not isinstance(data, dict):
        return False
    if data.get("api_error") == LIMIT_API_ERROR:
        return True
    text = data.get("result")
    return (data.get("is_error") is True
            and data.get("api_error_status") == LIMIT_HTTP_STATUS
            and isinstance(text, str) and text.startswith(LIMIT_TEXT_PREFIXES))


def parse_reset(text, now=None):
    """The reset time in a limit message, as an aware UTC datetime, or None.

    `now` (aware; default: the current time) places a time with no date: the
    CLI leaves out the date only for a reset within 24 hours, so it is the
    next such time after `now`. None when the text has no `resets` part, or
    names an unknown zone or an impossible date."""
    from zoneinfo import ZoneInfo
    if not isinstance(text, str):
        return None
    m = _RESET_RE.search(text)
    if not m:
        return None
    try:
        zone = ZoneInfo(m["zone"])
    except (ValueError, OSError, KeyError):
        return None
    hour = int(m["hour"])
    minute = int(m["minute"] or 0)
    if not 1 <= hour <= 12 or minute > 59:
        return None
    hour = hour % 12 + (12 if m["ampm"] == "pm" else 0)
    local_now = (now or datetime.now(timezone.utc)).astimezone(zone)
    try:
        if m["mon"] is None:
            at = local_now.replace(hour=hour, minute=minute, second=0, microsecond=0)
            if at < local_now:
                at = (at + timedelta(days=1)).replace(hour=hour, minute=minute)
        else:
            if m["mon"] not in _MONTHS:
                return None
            year = int(m["year"]) if m["year"] else local_now.year
            at = datetime(year, _MONTHS.index(m["mon"]) + 1, int(m["day"]),
                          hour, minute, tzinfo=zone)
    except ValueError:
        return None
    return at.astimezone(timezone.utc)


def turn_limit(path, now=None):
    """(throttled, until) for a turn's result file.

    `throttled` is True if the usage limit ended the turn (`is_usage_limit`).
    `until` is the reset as an ISO 8601 UTC string, or None when the message
    gives none or it cannot be read."""
    data = read_turn_json(path)
    if not is_usage_limit(data):
        return False, None
    at = parse_reset(data.get("result"), now)
    return True, (at.replace(microsecond=0).isoformat() if at is not None else None)


def exit_state(exit_code, json_ok, text=None, throttled=False):
    """The state after a turn exits (plan decisions 16, 17, 22 and 35).

    - the usage limit ended the turn   -> THROTTLED (decision 35; the CLI
                                          exits 1 here, so this comes first)
    - non-zero exit, or no JSON result -> STOPPED  (decision 16)
    - clean exit                       -> report_state(report_status(text)):
                                          FINISHED on `done`, else WAITING

    `text` is the turn's final `result` text (`read_result`); `throttled`
    comes from `turn_limit`. The turn script is the only writer of this
    state; there is no `Stop` hook (decision 22)."""
    if throttled and json_ok:
        return THROTTLED
    if exit_code != 0 or not json_ok:
        return STOPPED
    return report_state(report_status(text))


def turn_started(rdir, turn, pid, turn_pid=None):
    """Record that turn `turn` is live as claude process `pid`, under the
    turn script `turn_pid` (decision 32). Returns the record."""
    status = read_status(rdir)
    status.update(state=RUNNING, turn=int(turn), pid=pid, turn_pid=turn_pid,
                  exit_code=None, result_file=None, throttled_until=None)
    write_status(rdir, status)
    return status


def turn_exited(rdir, turn, exit_code, json_ok, text=None, throttled=False,
                until=None):
    """Record that turn `turn` exited with `exit_code`. Returns the record.

    `json_ok` and `text` come from `read_result` on the turn's result file;
    `throttled` and `until` from `turn_limit`. `throttled_until` is set only
    when the new state is THROTTLED."""
    status = read_status(rdir)
    state = exit_state(exit_code, json_ok, text, throttled)
    status.update(state=state,
                  turn=int(turn), pid=None, turn_pid=None, exit_code=int(exit_code),
                  result_file=result_file(turn),
                  throttled_until=until if state == THROTTLED else None)
    write_status(rdir, status)
    return status


# The variables `make` exports to a recipe that a turn must not inherit
# (decision 30; open question 13). GNU make exports MAKEFLAGS, MAKELEVEL,
# MFLAGS and MAKEOVERRIDES to every recipe, and each command-line variable
# too. The Makefile's targets read ARGS, RUN and FILE from the command line.
# Left in place, every `make` the child runs gets the leader's values: its
# `make runs` became `runs.py list <the leader's start-work ARGS>`.
MAKE_ENV_VARS = ("MAKEFLAGS", "MAKELEVEL", "MFLAGS", "MAKEOVERRIDES",
                 "ARGS", "RUN", "FILE")


def turn_env(environ=None):
    """The environment for a turn: the caller's, without MAKE_ENV_VARS.

    Nothing else is removed. The turn script passes this environment on to
    `claude` unchanged, so it covers both."""
    import os
    env = dict(os.environ if environ is None else environ)
    for name in MAKE_ENV_VARS:
        env.pop(name, None)
    return env


def spawn_turn(rid, rdir, turn, resume=False):
    """Start `run-turn.py` for `turn` of run `rid`, detached; return its PID.

    The launch (turn 1) and a reply (turn n+1, `resume=True`) both start a
    turn this way. `start_new_session` puts the turn script in a new session
    and process group, like `setsid`: the end of the caller's shell, its
    SIGHUP, or a kill of the caller's process group does not reach it. Its
    own output goes to the turn's stderr file, ahead of claude's. Its
    environment is `turn_env()`: a turn started through `make` does not see
    the leader's `make` variables."""
    import subprocess
    import sys
    argv = [sys.executable, str(Path(__file__).resolve().parent / "run-turn.py"),
            "--run", rid, "--turn", str(int(turn))]
    if resume:
        argv.append("--resume")
    (Path(rdir) / TURNS_DIR).mkdir(parents=True, exist_ok=True)
    err = open(Path(rdir) / stderr_file(turn), "a")
    try:
        proc = subprocess.Popen(argv, cwd=str(rdir), stdin=subprocess.DEVNULL,
                                stdout=err, stderr=err, env=turn_env(),
                                start_new_session=True, close_fds=True)
    finally:
        err.close()
    return proc.pid


_RUN_LOCK = ".run.lock"


_START_LOCK = ".start.lock"


@contextlib.contextmanager
def start_locked(runs_dir=None):
    """Hold the launch lock for a check-then-create across all runs.

    Two on-main launches of one repo at once would each see no open on-main
    run and both start (decision 26). Two launches at the open-run limit
    would each see room for one (decision 33). The launch checks and writes
    the new run's status.json under this lock."""
    folder = Path(runs_dir or RUNS_DIR)
    folder.mkdir(parents=True, exist_ok=True)
    with open(folder / _START_LOCK, "a") as fh:
        fcntl.flock(fh.fileno(), fcntl.LOCK_EX)
        try:
            yield folder
        finally:
            fcntl.flock(fh.fileno(), fcntl.LOCK_UN)


@contextlib.contextmanager
def run_locked(rdir):
    """Hold an exclusive lock on one run for a check-then-start.

    A reply reads the state, refuses `running`, writes `running` and starts
    the turn under this lock, so two replies at once cannot both start a turn
    on the one session (open question 12)."""
    with open(Path(rdir) / _RUN_LOCK, "a") as fh:
        fcntl.flock(fh.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(fh.fileno(), fcntl.LOCK_UN)


def _upgrade(data):
    """A v1, v3, v4 or v5 record as v6. Anything else is returned as is.

    v1 gains `ended_at: null`; v1 and v3 gain `mode: branch`, because every
    run before v4 was a branch run; v1, v3 and v4 gain `turn_pid: null`; all
    four gain `throttled_until: null`. A record that already holds a later
    version's field is not upgraded, so `validate` refuses it."""
    if not isinstance(data, dict) or data.get("schema") not in _UPGRADABLE \
            or "throttled_until" in data:
        return data
    v = data["schema"]
    if (v == 1 and "ended_at" in data) or (v in (1, 3) and "mode" in data) \
            or (v == 4 and "mode" not in data) \
            or (v in (1, 3, 4) and "turn_pid" in data) \
            or (v == 5 and "turn_pid" not in data):
        return data
    up = dict(data, schema=SCHEMA_VERSION, throttled_until=None)
    up.setdefault("turn_pid", None)
    up.setdefault("mode", MODE_BRANCH)
    up.setdefault("ended_at", None)
    return up


def read_status(rdir):
    """Read and validate `<rdir>/status.json`. Raises RunStatusError if invalid.

    A v1, v3, v4 or v5 record is upgraded in memory (`_upgrade`); the file is
    not rewritten."""
    p = Path(rdir) / STATUS_FILE
    try:
        data = json.loads(p.read_text())
    except json.JSONDecodeError as e:
        raise RunStatusError(f"{p}: not valid JSON: {e}") from None
    return validate(_upgrade(data))


# ---------------------------------------------------------------------------
# The machine-local list of open work-start worktrees (decision 20).
# ---------------------------------------------------------------------------
WORKTREES_FILE = "worktrees.json"
_WORKTREES_LOCK = ".worktrees.lock"
WORKTREES_SCHEMA = 1

# Every entry field, in file order: (name, allowed types, nullable).
WORKTREE_FIELDS = (
    ("name",             _STR, False),  # entry name, unique beside repos.yml's
    ("path",             _STR, False),  # relative to the workspace root
    ("branch",           _STR, False),  # the run's branch
    ("parent_repo_path", _STR, False),  # the parent checkout, relative to the root
    ("run",              _STR, True),   # the run ID that made it; null for none
)
WORKTREE_FIELD_NAMES = tuple(f[0] for f in WORKTREE_FIELDS)


def worktrees_path(runs_dir=None):
    """`.workspace/runs/worktrees.json`. Does not create it."""
    return Path(runs_dir or RUNS_DIR) / WORKTREES_FILE


def validate_worktree(entry):
    """Raise RunStatusError unless `entry` has exactly WORKTREE_FIELDS."""
    if not isinstance(entry, dict):
        raise RunStatusError(f"worktree entry must be an object, got {type(entry).__name__}")
    missing = [n for n in WORKTREE_FIELD_NAMES if n not in entry]
    extra = sorted(set(entry) - set(WORKTREE_FIELD_NAMES))
    if missing or extra:
        raise RunStatusError(f"worktree entry fields: missing {missing}, unknown {extra}")
    for name, types, nullable in WORKTREE_FIELDS:
        v = entry[name]
        if v is None and nullable:
            continue
        if not isinstance(v, types) or not v:
            raise RunStatusError(f"worktree entry field {name!r} has bad value {v!r}")
    return entry


def read_worktrees(runs_dir=None):
    """The open work-start worktrees, in the order they were added.

    No file means none. A file that does not match the schema raises
    RunStatusError: a reader must not quietly lose sight of a worktree."""
    p = worktrees_path(runs_dir)
    try:
        data = json.loads(p.read_text())
    except FileNotFoundError:
        return []
    except json.JSONDecodeError as e:
        raise RunStatusError(f"{p}: not valid JSON: {e}") from None
    if not isinstance(data, dict) or data.get("schema") != WORKTREES_SCHEMA \
            or not isinstance(data.get("worktrees"), list):
        raise RunStatusError(f"{p}: expected {{schema: {WORKTREES_SCHEMA}, worktrees: [...]}}")
    return [validate_worktree(e) for e in data["worktrees"]]


@contextlib.contextmanager
def _worktrees_locked(runs_dir=None):
    """Hold an exclusive lock for one read-change-write of the list.

    Two launches at once each add an entry; without the lock the second
    rename would drop the first one's entry."""
    folder = Path(runs_dir or RUNS_DIR)
    folder.mkdir(parents=True, exist_ok=True)
    with open(folder / _WORKTREES_LOCK, "a") as fh:
        fcntl.flock(fh.fileno(), fcntl.LOCK_EX)
        try:
            yield folder
        finally:
            fcntl.flock(fh.fileno(), fcntl.LOCK_UN)


def _write_worktrees(folder, entries):
    body = json.dumps({"schema": WORKTREES_SCHEMA,
                       "worktrees": [{n: e[n] for n in WORKTREE_FIELD_NAMES}
                                     for e in entries]}, indent=2) + "\n"
    return write_atomic(folder, WORKTREES_FILE, body)


def add_worktree(*, name, path, branch, parent_repo_path, run=None, runs_dir=None):
    """Add one entry. Refuses a name or path that is already listed."""
    entry = validate_worktree({"name": name, "path": path, "branch": branch,
                               "parent_repo_path": parent_repo_path, "run": run})
    with _worktrees_locked(runs_dir) as folder:
        entries = read_worktrees(folder)
        for e in entries:
            if e["name"] == name or e["path"] == path:
                raise RunStatusError(
                    f"worktree '{e['name']}' at {e['path']} is already listed")
        _write_worktrees(folder, entries + [entry])
    return entry


def worktrees_of_run(rid, runs_dir=None):
    """The listed entries whose `run` is `rid` (one, for a run start-work made)."""
    return [e for e in read_worktrees(runs_dir) if e["run"] == rid]


def remove_worktree(name, runs_dir=None):
    """Drop the entry named `name`. Returns it, or None if it was not listed."""
    with _worktrees_locked(runs_dir) as folder:
        entries = read_worktrees(folder)
        hit = next((e for e in entries if e["name"] == name), None)
        if hit is not None:
            _write_worktrees(folder, [e for e in entries if e is not hit])
    return hit


if __name__ == "__main__":
    # `_runs_lib.py worktree-paths`: one listed path per line, for guard.sh.
    import sys
    if sys.argv[1:] == ["worktree-paths"]:
        try:
            _listed = read_worktrees()
        except RunStatusError as _err:
            sys.exit(f"_runs_lib: {_err}")
        for _e in _listed:
            print(_e["path"])
    else:
        sys.exit("usage: _runs_lib.py worktree-paths")
