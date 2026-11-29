"""The run directory and its `status.json` record — the one place the schema lives.

A RUN is one background child session the leader starts on one task in one
child repo (`dispatch`). Each run gets a directory:

    .workspace/runs/<YYYY-MM-DD>-<repo>-<task>/
        status.json            the record (schema below)
        settings.json          the run's --settings file         (launch, 002)
        hook.log               problems the Stop hook met        (Stop hook, 003)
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

THE SCHEMA IS DEFINED HERE ONLY. The turn script, the Stop hook and the status
verbs import FIELDS, STATES and the helpers below; none of them restates a field
name. Add a field here, bump SCHEMA_VERSION if a reader could misread an old
file, and update the plan's table that cites this module.

Every write is atomic: a temporary file in the run directory, then
os.replace(). The turn script and the Stop hook both write, so a reader must
never see a half-written file. Atomic replace does not merge two writers'
changes: each writer reads, updates, and writes the whole record, and the last
rename wins. Who writes which field, and when, is the writers' contract.

THE OPEN WORK-START WORKTREES ARE LISTED HERE TOO (`dispatch` decision 20):

    .workspace/runs/worktrees.json   one entry per open work-start worktree

`add-worktree.py` adds an entry and `remove-worktree.py` drops it. `status.py`
and `guard.sh` read it; nothing that reads the committed `repos.yml`
(bootstrap, the rollup, the routine gate, `sources`, the README roster) does.
It is a second file, not the run's `status.json`, for three reasons:

  * `make add-worktree` can make a worktree with no run, so no status.json;
  * a run's record outlives its worktree (open question 6), and status.json has
    no field that says the worktree was removed;
  * the worktree exists before the launch writes status.json.

An entry holds what a reader needs to treat it like a `type: worktree` entry
(WORKTREE_FIELDS), plus the run ID that made it, if any. It does not copy the
run's other fields; follow `run` to its status.json for those.

Stdlib only, so the hook can import it without the workspace's PyYAML.
"""
import contextlib
import fcntl
import json
import os
import re
import tempfile
from datetime import date as _date
from datetime import datetime, timezone
from pathlib import Path

# .workspace/scripts/_runs_lib.py -> .workspace -> the workspace root.
WORKSPACE_DIR = Path(__file__).resolve().parent.parent
RUNS_DIR = WORKSPACE_DIR / "runs"

STATUS_FILE = "status.json"
SETTINGS_FILE = "settings.json"
TURNS_DIR = "turns"
HOOK_LOG = "hook.log"

# 2 (dispatch 003): adds `hook_turn` and `hook_at`, the Stop hook's turn-end mark.
SCHEMA_VERSION = 2

# The run states. `001` reserves the names; the writers set them.
#   running   a turn process is live.
#   waiting   the last turn exited cleanly and the child is not done.
#   finished  the last turn exited cleanly and the child reported `done`.
#   stopped   the last turn exited non-zero, or left no JSON result.
# The waiting/finished rule (plan decision 17) is `report_state` below; the
# Stop hook (`003`) applies it.
RUNNING, WAITING, FINISHED, STOPPED = "running", "waiting", "finished", "stopped"
STATES = (RUNNING, WAITING, FINISHED, STOPPED)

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
    ("worktree",     _STR,  False),   # at launch: absolute worktree path
    ("branch",       _STR,  False),   # at launch: branch name
    ("session_id",   _STR,  False),   # at launch, before turn 1: the --session-id UUID
    ("name",         _STR,  False),   # at launch: child:<repo>:<task>, the -n value
    ("state",        _STR,  False),   # every write: one of STATES
    ("turn",         _INT,  False),   # every turn: number of the current or last turn
    ("pid",          _INT,  True),    # turn start; null at exit
    ("exit_code",    _INT,  True),    # turn exit; null while a turn runs
    ("result_file",  _STR,  True),    # turn exit: turns/<n>.json of the last turn
    ("hook_turn",    _INT,  True),    # Stop hook: the last turn it marked; null before
    ("hook_at",      _STR,  True),    # Stop hook: ISO 8601 time of that mark
    ("started_at",   _STR,  False),   # at launch: ISO 8601
    ("updated_at",   _STR,  False),   # every write: ISO 8601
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
               state=RUNNING, pid=None):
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
        "hook_turn": None,
        "hook_at": None,
        "started_at": t,
        "updated_at": t,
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


# The report block's `Status:` values (plan decision 17).
REPORT_DONE, REPORT_BLOCKED, REPORT_NEEDS_DECISION = "done", "blocked", "needs-decision"
REPORT_STATUSES = (REPORT_DONE, REPORT_BLOCKED, REPORT_NEEDS_DECISION)


def report_state(report_status):
    """Decision 17: the state a clean turn end gives, from the report block.

    `done` gives FINISHED. `blocked`, `needs-decision`, no report block
    (None), or any other value gives WAITING. So a run is FINISHED only when
    the child says `done`."""
    return FINISHED if report_status == REPORT_DONE else WAITING


def exit_state(current, exit_code, json_ok):
    """The state after a turn exits, given the state just before the write.

    - non-zero exit, or no JSON result      -> STOPPED  (plan decision 16)
    - clean exit, state still RUNNING       -> WAITING
    - clean exit, state WAITING or FINISHED -> kept

    WAITING is the neutral state for a clean exit: it claims nothing, and the
    leader reads the result. Choosing FINISHED from the child's report block is
    decision 17, which the Stop hook applies (`003`, `turn_ended`). The hook
    fires before the process exits, so a state it set for this turn is kept.
    A crash still gives STOPPED, whatever the hook set."""
    if exit_code != 0 or not json_ok:
        return STOPPED
    if current in (WAITING, FINISHED):
        return current
    return WAITING


def turn_started(rdir, turn, pid):
    """Record that turn `turn` is live as process `pid`. Returns the record."""
    status = read_status(rdir)
    status.update(state=RUNNING, turn=int(turn), pid=pid, exit_code=None, result_file=None)
    write_status(rdir, status)
    return status


def turn_exited(rdir, turn, exit_code, json_ok):
    """Record that turn `turn` exited with `exit_code`. Returns the record."""
    status = read_status(rdir)
    status.update(state=exit_state(status["state"], exit_code, json_ok),
                  turn=int(turn), pid=None, exit_code=int(exit_code),
                  result_file=result_file(turn))
    write_status(rdir, status)
    return status


class HookSkipped(Exception):
    """The Stop hook found a record it must not change. The message says why."""


def turn_ended(rdir, session_id, state):
    """The Stop hook's write: mark the end of the live turn, and set `state`.

    `state` comes from `report_state`. The mark is `hook_turn` (the record's
    current turn) and `hook_at`; `write_status` stamps `updated_at`. Raises
    HookSkipped, and writes nothing, when:

      * `session_id` is not the run's session (the hook was given to another
        session), or
      * no turn is live: `pid` is null, so the turn script is not running a
        turn. A hook outside a turn the turn script runs must not move the
        state; the turn script owns `stopped` and the exit record.

    Returns the record written."""
    if state not in (WAITING, FINISHED):
        raise RunStatusError(f"the Stop hook sets waiting or finished, not {state!r}")
    status = read_status(rdir)
    if session_id != status["session_id"]:
        raise HookSkipped(
            f"session {session_id!r} is not this run's session {status['session_id']!r}")
    if status["pid"] is None:
        raise HookSkipped(f"no live turn (state {status['state']}, pid null)")
    stamp = now_iso()
    status.update(state=state, hook_turn=status["turn"], hook_at=stamp)
    write_status(rdir, status)
    return read_status(rdir)


def hook_log(rdir, message):
    """Append one line to `<rdir>/hook.log`. Never raises."""
    try:
        with open(Path(rdir) / HOOK_LOG, "a") as fh:
            fh.write(f"{now_iso()} {message}\n")
    except OSError:
        pass


STOP_HOOK_SCRIPT = Path(__file__).resolve().parent / "stop-hook.py"
STOP_HOOK_TIMEOUT = 30  # seconds; the hook reads two small files at most


def stop_hook_settings(rdir):
    """The `hooks` value of a run's settings.json: one `Stop` hook.

    The command names the script by absolute path, and the run directory by
    absolute path, so it does not depend on the child's working directory.
    `--settings` hooks merge with the child's own (2.1.332, `003` step 1), so
    this adds a hook and disables none."""
    import shlex
    cmd = " ".join(shlex.quote(a) for a in (
        "python3", str(STOP_HOOK_SCRIPT), "--run-dir", str(Path(rdir).resolve())))
    return {"Stop": [{"hooks": [{"type": "command", "command": cmd,
                                 "timeout": STOP_HOOK_TIMEOUT}]}]}


def read_status(rdir):
    """Read and validate `<rdir>/status.json`. Raises RunStatusError if invalid."""
    p = Path(rdir) / STATUS_FILE
    try:
        data = json.loads(p.read_text())
    except json.JSONDecodeError as e:
        raise RunStatusError(f"{p}: not valid JSON: {e}") from None
    return validate(data)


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
