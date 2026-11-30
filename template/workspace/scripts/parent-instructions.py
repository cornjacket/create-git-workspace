#!/usr/bin/env python3
"""List the parent instruction files a child session must not load.

  parent-instructions.py list <start-dir> [--keep PATH]...
      Print every CLAUDE.md, CLAUDE.local.md, .claude/CLAUDE.md and
      .claude/rules/**/*.md between <start-dir>'s parent and /, one absolute
      path per line, nearest first.
      Never prints the user's global files (~/.claude/).

  parent-instructions.py run-settings --run <run-id> --start <worktree> [--keep PATH]...
      Write .workspace/runs/<run-id>/settings.json: the run's --settings file,
      with that list as claudeMdExcludes, and nothing else (no hooks; decision 22).
      The launch (dispatch 002) calls this.

--keep takes an absolute path and may repeat. Reading `keep` from config.yml
waits on dogfood 32, open question 3 (how a keep entry names a file).

The logic lives in _instructions_lib.py; see its docstring for the rule.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from _instructions_lib import (  # noqa: E402
    InstructionsError, parent_instruction_files, write_run_settings,
)
from _runs_lib import RunStatusError, run_dir  # noqa: E402


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_list = sub.add_parser("list", help="print the parent instruction files")
    p_list.add_argument("start", help="the child's directory (repo or worktree)")
    p_list.add_argument("--keep", action="append", default=[], metavar="PATH")

    p_run = sub.add_parser("run-settings", help="write a run's settings.json")
    p_run.add_argument("--run", required=True, metavar="RUN_ID")
    p_run.add_argument("--start", required=True, metavar="DIR")
    p_run.add_argument("--keep", action="append", default=[], metavar="PATH")

    a = ap.parse_args(argv)
    try:
        if a.cmd == "list":
            for p in parent_instruction_files(a.start, keep=a.keep):
                print(p)
        else:
            print(write_run_settings(run_dir(a.run), a.start, keep=a.keep))
    except (InstructionsError, RunStatusError) as e:
        print(f"parent-instructions: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
