#!/usr/bin/env python3
"""Delete ended run folders older than the retention period (`dispatch` 005).

    runs-clean.py [--days N]            make runs-clean              (list only)
    runs-clean.py [--days N] --yes      make runs-clean ARGS="--yes" (delete)

A run folder is kept when its run ends (decision 24): the turn prompts and
replies are the only record of what each turn was told and answered. This
verb removes the old ones.

WITHOUT `--yes` IT ONLY LISTS what it would delete, and deletes nothing.

A folder is deleted only if ALL of these hold:

  - its status.json reads and is valid;
  - the run has ended (`ended_at` is set, by `make run-end`);
  - `ended_at` is more than N days ago;
  - no entry in the local worktree list names the run.

An open run, an unreadable record, or a folder with no status.json is never
deleted. Under `--yes`, each folder is checked again under the run's lock
(`_runs_lib.run_locked`) just before it is deleted.

N, IN ORDER: `--days N`; else `run_retention_days` in `.workspace/config.yml`;
else `_runs_lib.RETENTION_DAYS_DEFAULT` (30). N must be a whole number, 0 or
more; 0 means every ended run.

Changes no tracked wrapper file: run folders are machine-local.
"""
import argparse
import os
import shutil
import sys
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import _runs_lib as R  # noqa: E402
import _runs_reader as RR  # noqa: E402


def retention_days(cli_days):
    """(N, where it came from). Exits on a bad config value."""
    if cli_days is not None:
        return cli_days, "--days"
    from _status_lib import StatusError, load_config  # PyYAML, only when needed
    try:
        cfg = load_config()
    except StatusError as e:
        sys.exit(f"runs-clean: {e}")
    if R.RETENTION_CONFIG_KEY not in cfg:
        return R.RETENTION_DAYS_DEFAULT, "default"
    v = cfg[R.RETENTION_CONFIG_KEY]
    if isinstance(v, bool) or not isinstance(v, int) or v < 0:
        sys.exit(f"runs-clean: {R.RETENTION_CONFIG_KEY} in config.yml must be a "
                 f"whole number of days, 0 or more; got {v!r}")
    return v, "config.yml"


def candidates(days, runs_dir=None, now=None):
    """([(rid, ended_at)] to delete, [(rid, why kept)] for reported skips)."""
    now = now or datetime.now(timezone.utc)
    cutoff = now - timedelta(days=days)
    try:
        listed = {e["run"] for e in R.read_worktrees(runs_dir) if e["run"]}
    except R.RunStatusError as e:
        sys.exit(f"runs-clean: cannot read the local worktree list: {e}")
    delete, kept = [], []
    for rid in RR.run_ids(runs_dir):
        rdir = R.run_dir(rid, runs_dir)
        try:
            status = R.read_status(rdir)
        except FileNotFoundError:
            kept.append((rid, f"no {R.STATUS_FILE}"))
            continue
        except (R.RunStatusError, OSError, ValueError) as e:
            kept.append((rid, f"unreadable: {e}"))
            continue
        ended = R.ended_at_of(status)
        if ended is None:
            continue  # open runs are never candidates; not worth a line each
        if rid in listed:
            kept.append((rid, "ended, but a listed worktree still names it"))
        elif ended < cutoff:
            delete.append((rid, ended))
    return delete, kept


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--days", type=int, metavar="N",
                    help="retention in days (default: config.yml, else "
                         f"{R.RETENTION_DAYS_DEFAULT})")
    ap.add_argument("--yes", action="store_true", help="delete; without it, only list")
    a = ap.parse_args(argv)
    if a.days is not None and a.days < 0:
        ap.error("--days must be 0 or more")
    days, source = retention_days(a.days)
    delete, kept = candidates(days)
    print(f"[runs-clean] retention: {days} day(s) ({source}); "
          f"{'deleting' if a.yes else 'listing only (add --yes to delete)'}")
    for rid, why in kept:
        print(f"  keep    {rid}  ({why})")
    if not delete:
        print("[runs-clean] no ended run is older than that")
        return 0
    gone = 0
    for rid, ended in delete:
        rdir = R.run_dir(rid)
        if not a.yes:
            print(f"  would delete  {rid}  (ended {ended.isoformat()})")
            continue
        with R.run_locked(rdir):
            try:
                still = R.is_ended(R.read_status(rdir))
            except (R.RunStatusError, OSError, ValueError):
                still = False
            if not still:
                print(f"  keep    {rid}  (changed while cleaning)")
                continue
            shutil.rmtree(rdir)
        gone += 1
        print(f"  deleted {rid}  (ended {ended.isoformat()})")
    if a.yes:
        print(f"[runs-clean] deleted {gone} run folder(s)")
    else:
        print(f"[runs-clean] {len(delete)} folder(s) would be deleted; "
              "re-run with ARGS=--yes to delete them")
    return 0


if __name__ == "__main__":
    sys.exit(main())
