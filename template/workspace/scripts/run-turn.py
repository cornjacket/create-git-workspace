#!/usr/bin/env python3
"""Run one turn of a work-start run, and record its start and its exit.

    run-turn.py --run <run-id> --turn <n> [--resume]

A TURN is one `claude -p` process (`dispatch` 002). The launch (`start-work.py`)
starts turn 1 through this script. A reply (`004`) starts turn n+1 through it
with `--resume`. The script runs in the foreground; the launch detaches it.

What it does, in order:

  1. Reads `status.json`, `settings.json` and `turns/<n>.prompt.md` from the
     run directory. All three must exist.
  2. Starts, from the run's worktree:

        claude -p <session> -n <name> --permission-mode auto
          --output-format json --settings <run>/settings.json
          --add-dir <run> -- "<prompt>"
          < /dev/null > turns/<n>.json 2>> turns/<n>.stderr

     `<session>` is `--session-id <uuid>` for turn 1 and `-r <uuid>` with
     `--resume`. The `--` matters: `--add-dir` takes many values, and without
     it the prompt would be read as a second directory.
  3. Writes `state: running`, `turn: n`, the claude PID, its own PID as
     `turn_pid` (decision 32, for `run-stop --kill`), and clears
     `exit_code` / `result_file`.
  4. Waits. After the exit it writes `exit_code`, `result_file`, `pid: null`,
     `turn_pid: null`, `throttled_until` and the state, by
     `_runs_lib.exit_state`:

        the usage limit ended the turn (any exit code)      -> throttled (decision 35)
        exit non-zero, or turns/<n>.json empty or not JSON  -> stopped  (decision 16)
        clean exit, report block `Status: done`             -> finished (decision 17)
        clean exit, anything else                           -> waiting

     "Anything else" is `blocked`, `needs-decision`, no report block, the
     unfilled template line, or a JSON result with no `result` text. The
     report block is read from the `result` text of turns/<n>.json, the
     child's final message (`_runs_lib.report_status`).

     THROTTLED: the result JSON says the Claude subscription's usage limit
     ended the turn (`_runs_lib.turn_limit`; the evidence is in decision
     35). `throttled_until` is the reset time from the message, as ISO
     8601 UTC, or null when it gives none. The CLI exits 1 here, so the
     check comes before the exit-code rule. Nothing continues the run by
     itself: `make run-reply` does, as for `waiting` (`015` defers an
     automatic resume).

THIS SCRIPT IS THE ONLY WRITER OF A TURN'S END STATE (decision 22). There is
no `Stop` hook. The state leaves `running` in the same write that records the
exit, after the process has exited, so no reader sees `waiting` or `finished`
while `pid` is still set. (A turn script killed with SIGKILL writes nothing,
so a dead PID under `running` is still possible; `004` shows that mismatch.)

THE EXIT CODE. A turn killed by a signal records 128 + the signal number, as a
shell does (SIGTERM -> 143). A missing `claude` records 127.

SIGNALS. SIGTERM, SIGINT and SIGHUP sent to THIS script are passed on to the
claude process, and the exit is recorded as usual. So `kill` on either PID
leaves `state: stopped`.

Every status.json field is read and written through `_runs_lib.py`; this
script names none of them as strings of its own.

Stdlib only, like `_runs_lib.py`.
"""
import argparse
import os
import signal
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402

PERMISSION_MODE = "auto"  # plan decision 7; never bypassPermissions (decision 5)
FORWARDED = (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)


def claude_command(status, rdir, prompt, resume=False):
    """The argv of one turn. `status` is the run's record."""
    _worktree, session_id, name = R.turn_launch(status)
    session = ["-r", session_id] if resume else ["--session-id", session_id]
    return [
        "claude", "-p", *session,
        "-n", name,
        "--permission-mode", PERMISSION_MODE,
        "--output-format", "json",
        "--settings", str(Path(rdir) / R.SETTINGS_FILE),
        "--add-dir", str(rdir),
        "--", prompt,
    ]


def exit_code_of(returncode):
    """A Popen return code as a shell would report it: a signal is 128 + n."""
    return 128 - returncode if returncode < 0 else returncode


def record_exit(rdir, turn, code):
    """Write the exit record for `turn` and return the new status."""
    path = Path(rdir) / R.result_file(turn)
    json_ok, text = R.read_result(path)
    throttled, until = R.turn_limit(path)
    return R.turn_exited(rdir, turn, code, json_ok, text, throttled, until)


def run_turn(rdir, turn, resume=False):
    """Run turn `turn` in the run directory `rdir`. Returns the exit code."""
    rdir = Path(rdir)
    status = R.read_status(rdir)
    if not (rdir / R.SETTINGS_FILE).is_file():
        raise R.RunStatusError(f"{rdir / R.SETTINGS_FILE} is missing")
    prompt = (rdir / R.prompt_file(turn)).read_text()
    (rdir / R.TURNS_DIR).mkdir(exist_ok=True)

    argv = claude_command(status, rdir, prompt, resume=resume)
    child = {"proc": None}

    def forward(signum, _frame):
        if child["proc"] is not None and child["proc"].poll() is None:
            child["proc"].send_signal(signum)

    for s in FORWARDED:
        signal.signal(s, forward)

    with open(rdir / R.result_file(turn), "w") as out, \
            open(rdir / R.stderr_file(turn), "a") as err:
        try:
            proc = subprocess.Popen(argv, cwd=R.turn_launch(status)[0],
                                    stdin=subprocess.DEVNULL, stdout=out, stderr=err)
        except OSError as e:
            print(f"run-turn: cannot start claude: {e}", file=err, flush=True)
            record_exit(rdir, turn, 127)
            return 127
        child["proc"] = proc
        try:
            R.turn_started(rdir, turn, proc.pid, os.getpid())
        except (R.RunStatusError, OSError) as e:
            # Still wait and record the exit: the turn must not look live.
            print(f"run-turn: cannot record the turn start: {e}", file=err, flush=True)
        returncode = proc.wait()

    code = exit_code_of(returncode)
    record_exit(rdir, turn, code)
    return code


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--run", required=True, metavar="RUN_ID")
    ap.add_argument("--turn", required=True, type=int, metavar="N")
    ap.add_argument("--resume", action="store_true",
                    help="resume the run's session (-r) instead of starting it")
    a = ap.parse_args(argv)
    if a.turn < 1:
        ap.error("--turn must be 1 or more")
    try:
        rdir = R.run_dir(a.run)
        return run_turn(rdir, a.turn, resume=a.resume)
    except (R.RunStatusError, OSError) as e:
        print(f"run-turn: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
