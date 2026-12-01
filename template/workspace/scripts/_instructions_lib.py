"""The parent instruction files a child session must not load — the one lister.

Claude Code loads instruction files from a session's working directory up to
`/`. It does not stop at a git root. So a session in a child repo also loads
the wrapper's `CLAUDE.md`, and any umbrella file above the wrapper. Those rules
are written for the leader, not for a child (`dogfood` 32).

THE RULE. A child session loads only its own files and the user's global files
(`~/.claude/CLAUDE.md`, `~/.claude/rules/`). Every other instruction file
between the child and `/` goes into `claudeMdExcludes`. A `keep` list names
parent files that must still reach the child.

ONE LISTER, TWO ENTRY POINTS. The leader's launch (`dispatch` 002) writes the
list into a run's `--settings` file (`run_settings` below). Tabs the user opens
in a child get it through the child's untracked `.claude/settings.local.json`
(`dogfood` 32's own writer, not built yet). Both read `parent_instruction_files`.

WHAT IT LISTS. For each directory from the start directory's PARENT up to `/`:

    <dir>/CLAUDE.md
    <dir>/CLAUDE.local.md
    <dir>/.claude/CLAUDE.md          (Claude Code loads this form too)
    <dir>/.claude/rules/**/*.md      (recursive: subfolders of rules/ load too)

NO HARDCODED PATHS. The generator does not know what sits above a workspace,
so the lister walks the real tree. The one name it uses is the user's home,
from `Path.home()` (`$HOME`), and only to SKIP the user's global files: at
`~`, `.claude/rules/` is the user's global rules folder. `~/CLAUDE.md` is an
ordinary parent and is listed. At `~`, `.claude/CLAUDE.md` IS the user's
global file, so it is never listed either.

PHYSICAL PATHS. A session started through a symlink runs at the physical path
(`dogfood` 32 fact 5), so the start directory is resolved first. Each listed
path is the absolute path of the file as the walk found it.

Stdlib only, like `_runs_lib.py`, so the launch can import it
without the workspace's PyYAML.
"""
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from _runs_lib import SETTINGS_FILE, write_atomic  # noqa: E402

INSTRUCTION_FILES = ("CLAUDE.md", "CLAUDE.local.md")
# `<dir>/.claude/CLAUDE.md`: listed in every parent folder except `~`, where it
# is the user's global file (plan decision 10 keeps that one).
DOT_CLAUDE_FILE = Path(".claude") / "CLAUDE.md"
RULES_DIR = Path(".claude") / "rules"


class InstructionsError(ValueError):
    """A bad start directory or `keep` entry."""


def _keep_set(keep):
    """`keep` as a set of absolute paths, each as given and as resolved.

    Entries must be absolute. How `config.yml` names a `keep` file is still
    open (`dogfood` 32, open question 3), so the caller resolves the names and
    passes absolute paths."""
    out = set()
    for k in keep or ():
        p = Path(k)
        if not p.is_absolute():
            raise InstructionsError(f"keep entry {k!r} is not an absolute path")
        out.add(str(p))
        out.add(str(p.resolve()))
    return out


def _rules(d, home):
    """The `.claude/rules/**/*.md` files in `d`, sorted; none at `home`."""
    if d == home:
        return []
    rules = d / RULES_DIR
    if not rules.is_dir():
        return []
    return sorted(p for p in rules.rglob("*.md") if p.is_file())


def parent_instruction_files(start, keep=(), home=None):
    """Every parent instruction file above `start`, nearest first, minus `keep`.

    Returns absolute path strings. `start` itself is the child: its own files
    are never listed. `home` defaults to `Path.home()`; tests pass a fixture."""
    start = Path(start)
    if not start.is_dir():
        raise InstructionsError(f"start directory {str(start)!r} does not exist")
    start = start.resolve()
    home = Path(home if home is not None else Path.home()).resolve()
    kept = _keep_set(keep)

    found = []
    for d in start.parents:
        for name in INSTRUCTION_FILES:
            p = d / name
            if p.is_file():
                found.append(p)
        if d != home and (d / DOT_CLAUDE_FILE).is_file():
            found.append(d / DOT_CLAUDE_FILE)
        found.extend(_rules(d, home))
    return [str(p) for p in found
            if str(p) not in kept and str(p.resolve()) not in kept]


# The Bash commands a child must not run (`dispatch` decision 31). Pushing
# and merging a pull request are the owner's gate (decisions 3, 25). Each
# form is listed bare and with arguments: `git push` alone must match too.
# THESE RULES ARE A GUARD, NOT A SANDBOX: a child that writes the push into
# a script, or calls git through another program, is not stopped.
RUN_DENY = (
    "Bash(git push)",
    "Bash(git push *)",
    "Bash(git -C * push)",
    "Bash(git -C * push *)",
    "Bash(gh pr merge)",
    "Bash(gh pr merge *)",
)


def run_settings(excludes):
    """The run's `--settings` object: `claudeMdExcludes` and `permissions.deny`.

    The deny list is RUN_DENY (decision 31). No `hooks` key: the turn script
    sets each turn's end state, so the run injects no hook (`dispatch`
    decision 22). The child's own hooks run as they would without dispatch."""
    return {"claudeMdExcludes": list(excludes),
            "permissions": {"deny": list(RUN_DENY)}}


def write_run_settings(rdir, start, keep=(), home=None):
    """Run the lister on `start` and write `<rdir>/settings.json` atomically.

    `rdir` comes from `_runs_lib.run_dir`. The launch calls this once; every
    later turn passes the same file (`dispatch` decision 12). Returns the path."""
    excludes = parent_instruction_files(start, keep=keep, home=home)
    body = json.dumps(run_settings(excludes), indent=2) + "\n"
    return write_atomic(rdir, SETTINGS_FILE, body)
