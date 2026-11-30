"""Shared helpers for the workspace status subsystem.

Ported from project-status's tools/_lib.py, with three structural changes that
come from the work living *inside* a workspace instead of in a standalone
tracker repo:

  * **No `tracked/` cache locally.** The child repos are already checked out
    beside the workspace at the paths `repos.yml` declares, so the local run
    reads them in place. The remote routine still has no checkouts of its own,
    so it falls back to the platform's pre-cloned sources.
  * **Plans moved up into the workspace.** A plan is *per-developer* intent, so
    it lives at `.workspace/daily-plans/<repo>/daily-plan.md` — in this developer's own
    workspace — not in the shared child repo where two developers would collide.
  * **Author-scoped telemetry.** Every git-log read filters `--author`, so each
    developer's rollup shows only their own commits. Required, not optional: the
    remote sandbox has no ambient git identity to fall back on.
"""
import json
import os
import subprocess
import sys
from datetime import date as _date
from datetime import datetime, timezone
from pathlib import Path

import yaml

# .workspace/scripts/_status_lib.py -> .workspace -> the workspace root.
WORKSPACE_DIR = Path(__file__).resolve().parent.parent
WORKSPACE_ROOT = WORKSPACE_DIR.parent

REPOS_YML = WORKSPACE_DIR / "repos.yml"
CONFIG_YML = WORKSPACE_DIR / "config.yml"
STATE_DIR = WORKSPACE_DIR / "state"
STATE_JSON = STATE_DIR / "state.json"
# The last verified answer to "does the routine pre-clone every enabled repo?",
# written by routine-sync.py. Cached because the check is a network round-trip
# and `make status` is meant to be instant; safe to cache because it carries a
# timestamp and re-derives, which is precisely what the hand-set flag it
# supersedes could not do.
ROUTINE_CHECK_JSON = STATE_DIR / "routine-check.json"
# NOTE: there is deliberately no ARCHIVE_DIR. `daily-plan-summary.md` is
# rewritten each run and its history is `git log -p` on that file; a dated copy
# under state/ duplicated that history on disk and grew without bound.
DAILY_PLANS_DIR = WORKSPACE_DIR / "daily-plans"
PROMPTS_DIR = WORKSPACE_DIR / "prompts"

# Top-level deliverables — the daily dashboard.
SUMMARY_MD = WORKSPACE_ROOT / "summary.md"
DAILY_PLAN_SUMMARY_MD = WORKSPACE_ROOT / "daily-plan-summary.md"

# The workspace's own plan slot. Aggregated FIRST: inter-repo work outranks any
# single repo's, and it is the tier that otherwise has nowhere to be seen.
WORKSPACE_PLAN_KEY = "_workspace"

# In a Claude remote routine the platform pre-clones every declared `source` at
# /home/user/<name> through an authenticated proxy. Direct clones from inside
# that sandbox hit a TLS-inspecting proxy and 401 even for public repos, so the
# pre-cloned trees MUST be reused.
PREBUILT_SOURCE_ROOT = Path("/home/user")

# Well-known SHA-1 of git's empty tree — the baseline range on a first run.
EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

DEFAULT_PRIORITY = 3

# The placeholder setup.sh writes when it cannot resolve an author. Reaching a
# status run with this still in place means the summary would be scoped to
# nobody, so the run refuses rather than emitting a silently-empty rollup.
AUTHOR_PLACEHOLDER = "CHANGEME@example.invalid"


class StatusError(RuntimeError):
    """A misconfiguration the operator must fix — reported, never worked around."""


# ---------------------------------------------------------------------------
# Config and membership
# ---------------------------------------------------------------------------
def load_config():
    if not CONFIG_YML.exists():
        raise StatusError(f"missing {CONFIG_YML} — is this a git-workspace?")
    with open(CONFIG_YML) as f:
        return yaml.safe_load(f) or {}


def workspace_name():
    return (load_config().get("name") or WORKSPACE_ROOT.name).strip()


def git_authors():
    """The emails the summary is scoped to. Hard-fails on an unresolved author.

    A wrong or empty author does not fail loudly on its own — it silently
    produces an empty rollup that looks like "you did nothing today". That is
    the failure mode worth refusing outright.
    """
    raw = load_config().get("git_author")
    authors = [raw] if isinstance(raw, str) else list(raw or [])
    authors = [str(a).strip() for a in authors if str(a).strip()]
    if not authors:
        raise StatusError(
            f"no git_author in {CONFIG_YML}. The summary is author-scoped, so "
            "the workspace must name whose commits to report."
        )
    if any(a == AUTHOR_PLACEHOLDER for a in authors):
        raise StatusError(
            f"git_author in {CONFIG_YML} is still the placeholder "
            f"'{AUTHOR_PLACEHOLDER}'. Replace it with your git email — otherwise "
            "the rollup would be scoped to nobody and silently come back empty."
        )
    return authors


def load_repos():
    """Normalized repo dicts from .workspace/repos.yml, in file order.

    The membership schema (name/url/path/type/branch/parent_repo_path) is the
    workspace's; the status flags (enabled/priority/report_inactivity) are
    project-status's, folded in here.
    """
    if not REPOS_YML.exists():
        return []
    with open(REPOS_YML) as f:
        data = yaml.safe_load(f) or {}
    out = []
    for r in data.get("repos") or []:
        name = r.get("name")
        if not name:
            continue
        out.append({
            "name": name,
            "url": r.get("url", ""),
            "path": r.get("path", name),
            "type": r.get("type", "standard"),
            "branch": r.get("branch", "main"),
            "parent_repo_path": r.get("parent_repo_path", ""),
            # One line of "what is this repo", seeded at registration and then
            # yours. Stored rather than re-scraped so a render is stable and a
            # bad guess can be corrected by hand.
            "description": (r.get("description") or "").strip(),
            "enabled": r.get("enabled", True),
            "report_inactivity": r.get("report_inactivity", True),
            # False = never inject the commit kernel into this repo's CLAUDE.md
            # (a generated CLAUDE.md, a test fixture). ABSENT MEANS INJECT, so
            # every entry written before the field existed behaves as before.
            # Written only by `add-repo --no-kernel` and `inject-kernel
            # --opt-out/--opt-in`.
            "inject_kernel": r.get("inject_kernel", True) is not False,
            # Phase two of registration — see routine_registered() below. ABSENT
            # MEANS INCOMPLETE: the default is False, not True, so a repo
            # registered before this field existed reads as outstanding (which
            # it is) instead of silently claiming to be done.
            "routine_registered": bool(r.get("routine_registered", False)),
            # Band, not a rank: ties are expected and fall back to repos.yml
            # order. Lower = more important; unset sorts last rather than
            # silently claiming the top band.
            "priority": int(r.get("priority", DEFAULT_PRIORITY)),
        })
    return out


def enabled_repos():
    return [r for r in load_repos() if r["enabled"]]


# ---------------------------------------------------------------------------
# Routine registration — the second, un-automatable half of `add-repo`
#
# Registering a repo is TWO phases and only the first can be automated:
#
#   1. `add-repo` writes repos.yml, clones, injects the kernel  — automatic
#   2. the repo is added to the scheduled routine's `sources`   — by hand, in
#      the Claude app, because neither setup.sh (no session) nor add-repo (no
#      API handle) can edit a routine
#
# Phase two is what makes the repo readable to the remote run: the sandbox has
# no checkouts and its egress proxy blocks anything not pre-declared. Skip it
# and the run does not fail — it reports the repo as unreadable and quietly
# omits it from the rollup (guide §5.2). A printed reminder does not survive a
# scrollback, so the outstanding state lives in repos.yml, where bootstrap
# replays it onto the next machine.
#
# ONE SOURCE OF TRUTH, RENDERED TWICE: the flag is authoritative; the `status`
# row and the `daily-plan-summary.md` banner are projections recomputed on every
# run. `routine-registered.py` is the only writer of a `true`.
# ---------------------------------------------------------------------------
ROUTINE_FLAG = "routine_registered"


def routine_configured():
    """Does this workspace have a scheduled routine at all?

    `routine_url` in config.yml is the record. A workspace deliberately without
    one is a supported configuration, not an unfinished setup — a personal
    workspace whose repos should never enter a remote run is the motivating
    case.
    """
    try:
        return bool((load_config().get("routine_url") or "").strip())
    except StatusError:
        return False


# How long a verified verdict is trusted before the gate wants a fresh one. A
# day's worth of drift is one missed rollup, so half a day is the useful
# resolution; anything shorter just spends network on a fact that changes when a
# human runs `add-repo`.
ROUTINE_CHECK_TTL_H = 12


def load_routine_check():
    """The last verdict written by `routine-sync.py --check`, or None.

    Returns None for absent, unreadable, or corrupt — never a partial dict. A
    caller that got half a verdict would compute a wrong answer confidently,
    which is the failure this whole seam exists to stop.
    """
    if not ROUTINE_CHECK_JSON.exists():
        return None
    try:
        with open(ROUTINE_CHECK_JSON) as f:
            v = json.load(f)
    except (json.JSONDecodeError, OSError, UnicodeDecodeError):
        return None
    return v if isinstance(v, dict) and "in_sync" in v and "checked_at" in v else None


def routine_check_age_hours(v=None):
    """Hours since the verdict was taken, or None if there isn't a usable one."""
    v = load_routine_check() if v is None else v
    if not v:
        return None
    try:
        t = datetime.fromisoformat(v["checked_at"])
    except (ValueError, TypeError, KeyError):
        return None
    if t.tzinfo is None:
        t = t.replace(tzinfo=timezone.utc)
    return (datetime.now(timezone.utc) - t).total_seconds() / 3600.0


def routine_check_fresh(ttl_hours=ROUTINE_CHECK_TTL_H, v=None):
    age = routine_check_age_hours(v)
    return age is not None and 0 <= age < ttl_hours


def routine_basis():
    """What the pending answer below is standing on: verified | flag | none.

    Reporters print this. A gate that cannot say whether it *checked* or merely
    *believed* is how the stale flag survived three days of wrong rollups.
    """
    if not routine_configured():
        return "none"
    return "verified" if routine_check_fresh() else "flag"


def routine_pending(repos=None):
    """Enabled repos whose phase-two registration is still outstanding.

    THE SINGLE ANSWER to "is any registration outstanding?" — every reporter
    routes through here, so the gate and the banner cannot drift apart. They
    once did: `status.py` read the flag directly while only the banner used this
    function, which meant a fix applied here silenced one and not the other.

    No routine means NO PHASE TWO, so nothing can be outstanding — for every
    repo, not some. That is why this is workspace-level rather than a per-repo
    opt-out field: a per-repo flag would carry the identical value on every row,
    which is the tell that the fact belongs one level up.

    TWO BASES, AND THE CHECKED ONE WINS. A fresh verdict from
    `routine-sync.py --check` is the routine's *actual* `sources`, so it decides
    — in both directions. It clears a repo whose flag was never set but which is
    genuinely pre-cloned, and it flags one whose flag says `true` while `sources`
    disagrees. That second case is not hypothetical: it is what happened to
    `create-ai-builder`, where the flag faithfully recorded that a human said
    they had done the edit, and the repo sat out three rollups.

    Falling back to the flag when no fresh verdict exists is deliberate. The
    alternative — refusing to answer without a network call — makes `make
    status` fail offline and inside the remote sandbox, where the flag is the
    only fact available. `routine_basis()` reports which one was used, so the
    fallback is stated rather than silent.

    Scoped to *enabled* repos: a repo with `enabled: false` is out of the run
    entirely, so it cannot be silently omitted from a rollup it never joins.
    """
    if not routine_configured():
        return []
    repos = enabled_repos() if repos is None else repos

    v = load_routine_check()
    if routine_check_fresh(v=v):
        missing = set(v.get("missing") or [])
        if not missing:
            return []
        return [r for r in repos if source_url(r, repos) in missing]

    return [r for r in repos if not r.get(ROUTINE_FLAG)]


def routine_hint(name):
    """The one wording of "here is how to clear it", shared by every reporter."""
    return (f"add '{name}' to the scheduled routine's `sources` "
            f"(.workspace/status-guide.md §5.2), then run: "
            f"make routine-registered ARGS=\"{name}\"")


def normalize_remote(remote):
    """A git remote as a browsable https URL, or None.

    Derived from repos.yml (single source of truth) rather than self-reported by
    each repo, so it cannot drift when a repo is renamed.

    ONE NORMALIZER, TWO CALLERS. `aggregate-plans.py` renders these as roster
    links; `routine-sync.py` compares them against the routine's pre-clone list.
    That second use is why this moved out of the renderer and into the library:
    repos.yml legitimately mixes forms (`git@github.com:o/r.git` beside
    `https://github.com/o/r.git`) while the routine stores bare https, so a
    comparison against un-normalized strings reports every repo as drifted. A
    second copy of this function is a second answer to "are these the same
    repo?", and the day they disagree the gate is wrong in whichever direction
    is quieter.
    """
    if not remote:
        return None
    r = remote.strip()
    if r.startswith("git@"):
        host_path = r[len("git@"):]
        if ":" not in host_path:
            return None
        host, path = host_path.split(":", 1)
        r = f"https://{host}/{path}"
    elif r.startswith("ssh://"):
        r = "https://" + r[len("ssh://"):]
        scheme, rest = r.split("://", 1)
        if "@" in rest.split("/", 1)[0]:
            r = f"{scheme}://{rest.split('@', 1)[1]}"
    elif not r.startswith(("http://", "https://")):
        return None
    return r[:-len(".git")] if r.endswith(".git") else r


def workspace_origin_url():
    """This workspace's own remote, normalized — or None if it has no origin.

    The workspace is itself a `source` of the routine (it is the checkout the run
    commits the rollup into) but it has no entry in repos.yml, so anything
    comparing the two lists has to know this URL or it will forever report the
    workspace as an unexpected extra.
    """
    r = git(["remote", "get-url", "origin"], cwd=WORKSPACE_ROOT, check=False)
    return normalize_remote(r.stdout.strip()) if r.returncode == 0 else None


def source_url(repo, repos=None):
    """The remote a repo is pre-cloned from, normalized.

    A worktree entry carries no `url` of its own — it hangs off a repo that is
    already present — so it resolves through `parent_repo_path`. The platform
    pre-clones by *repository*, not by checkout (task `12`), which is why three
    worktrees of one repo contribute one source and not three.
    """
    if repo.get("url"):
        return normalize_remote(repo["url"])
    parent = (repo.get("parent_repo_path") or "").strip("/")
    if not parent:
        return None
    for other in (load_repos() if repos is None else repos):
        if other["path"].strip("/") == parent and other.get("url"):
            return normalize_remote(other["url"])
    # Registered but not described in the lockfile: fall back to the checkout.
    d = WORKSPACE_ROOT / parent
    if (d / ".git").exists():
        r = git(["remote", "get-url", "origin"], cwd=d, check=False)
        if r.returncode == 0:
            return normalize_remote(r.stdout.strip())
    return None


def expected_sources(repos=None):
    """Normalized URLs the routine must pre-clone, one per enabled repo.

    Scoped to *enabled* repos for the same reason `routine_pending` is: a repo
    with `enabled: false` is out of the run entirely, so pre-cloning it would
    cost a clone per day for a repo nothing reads.
    """
    repos = enabled_repos() if repos is None else [r for r in repos if r.get("enabled", True)]
    seen, out = set(), []
    for r in repos:
        url = source_url(r, repos)
        if url and url not in seen:
            seen.add(url)
            out.append(url)
    return out


# ---------------------------------------------------------------------------
# Descriptions
#
# A repo's one-liner is seeded once, at registration, by reading the child's own
# prose — and then STORED in repos.yml. Re-scraping on every render would make
# the README change under you whenever a child edits its README, and would fail
# outright for a repo that is registered but not checked out on this machine.
# ---------------------------------------------------------------------------
DESCRIPTION_MAX = 160
# Below this a single sentence has usually said nothing ("`foo` is a generator.")
# — pull in the next one rather than storing a line that carries no signal.
DESCRIPTION_MIN = 60


def summarize_text(text, limit=DESCRIPTION_MAX, floor=DESCRIPTION_MIN):
    """Leading sentence(s) of `text`, capped at `limit`, cut on a word boundary."""
    import re

    text = " ".join((text or "").split())
    if not text:
        return ""
    out = ""
    for sentence in re.split(r"(?<=[.!?])\s+", text):
        candidate = f"{out} {sentence}".strip()
        if len(candidate) > limit:
            if len(out) >= floor:
                return out
            cut = candidate[:limit].rsplit(" ", 1)[0]
            return cut.rstrip(" ,;:—-") + "…"
        out = candidate
        if len(out) >= floor:
            break
    return out


def _is_decoration(line):
    """True for a badge row: images and links with no prose of their own.

    Badges are the common false positive — `[![build](img)](link)` starts with
    '[', not '!', so a simple prefix test walks straight past the filter and
    stores markup as the repo's description. Strip the image/link syntax and ask
    whether any words survive.
    """
    import re

    stripped = re.sub(r"!\[[^\]]*\]\([^)]*\)", "", line)          # ![alt](src)
    stripped = re.sub(r"\[\s*\]\([^)]*\)", "", stripped)          # []() leftovers
    return not re.search(r"[A-Za-z]{2}", stripped)


def _prose_paragraph(md):
    """First real prose paragraph of a Markdown doc: no heading, badge, comment,
    code fence, list, quote, or table row. Those are decoration; we want a
    sentence a human wrote about the project."""
    para = []
    in_fence = in_comment = False
    for raw in md.splitlines():
        line = raw.strip()
        if in_comment:
            if "-->" in line:
                in_comment = False
            continue
        if line.startswith("<!--"):
            in_comment = "-->" not in line
            continue
        if line.startswith("```"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        if not line:
            if para:
                break
            continue
        if line.startswith(("#", ">", "-", "*", "|", "!", "=")) or _is_decoration(line):
            if para:
                break
            continue
        para.append(line)
    return " ".join(para)


def refresh_readme():
    """Re-render README.md's roster block after a membership change.

    Every verb that writes repos.yml calls this, so the README cannot drift from
    the registry — a roster you have to remember to refresh is one that is
    wrong. Failures are reported but never fatal: the membership edit already
    succeeded and must not be rolled back over a dashboard.
    """
    script = Path(__file__).resolve().parent / "render-readme.py"
    if not script.exists():
        return
    r = subprocess.run([sys.executable, str(script)], capture_output=True, text=True)
    sys.stdout.write(r.stdout)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        sys.stderr.write("       (the membership change itself was written)\n")


def describe_remote(url):
    """GitHub's own one-line description for `url`, or "".

    Preferred over scraping prose, because it is the one field a human already
    wrote *as* a one-liner — the exact shape the roster wants — instead of a
    heuristic guess at which paragraph of a README is the summary.

    Returns "" for anything that is not a reachable GitHub repo: no `gh`, not
    authenticated, not GitHub, or simply no description set. All fall through to
    the README scrape; none is an error worth interrupting a clone over.
    """
    import shutil

    if not url or not shutil.which("gh"):
        return ""
    try:
        r = subprocess.run(
            ["gh", "repo", "view", url, "--json", "description", "-q", ".description"],
            capture_output=True, text=True, timeout=20,
        )
    except (OSError, subprocess.SubprocessError):
        return ""
    if r.returncode != 0:
        return ""
    return summarize_text(r.stdout.strip())


def describe_checkout(path):
    """A one-line description scraped from a checked-out repo, or "".

    README.md first, then CLAUDE.md — README is written for a newcomer, which is
    exactly the audience of the roster line.
    """
    path = Path(path)
    for candidate in ("README.md", "readme.md", "CLAUDE.md"):
        f = path / candidate
        if not f.is_file():
            continue
        try:
            text = f.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        summary = summarize_text(_prose_paragraph(text))
        if summary:
            return summary
    return ""


def prebuilt_source_path(name):
    """The platform's pre-cloned checkout for `name`, or None (remote only)."""
    if not os.environ.get("CLAUDE_CODE_REMOTE"):
        return None
    p = PREBUILT_SOURCE_ROOT / name
    return p if (p / ".git").exists() else None


def repo_dir(repo):
    """Where this repo's git history actually is, or None if unavailable.

    Locally that is the checkout sitting beside the workspace — no `tracked/`
    cache, because the working copies are right there. Remotely it is the
    pre-cloned source.
    """
    prebuilt = prebuilt_source_path(repo["name"])
    if prebuilt:
        return prebuilt
    d = WORKSPACE_ROOT / repo["path"]
    # Worktree-safe: a linked worktree's .git is a FILE, not a directory.
    return d if (d / ".git").exists() else None


# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------
def load_state():
    if not STATE_JSON.exists():
        return {}
    with open(STATE_JSON) as f:
        return json.load(f)


def save_state(state):
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with open(STATE_JSON, "w") as f:
        json.dump(state, f, indent=2, sort_keys=True)
        f.write("\n")


# ---------------------------------------------------------------------------
# Git
# ---------------------------------------------------------------------------
def git(args, cwd=None, check=True):
    return subprocess.run(
        ["git"] + args,
        cwd=str(cwd) if cwd else None,
        check=check,
        capture_output=True,
        text=True,
    )


def registered_checkout(name):
    """(main checkout folder, default branch) of registered repo `name`.

    The default branch is the entry's registered `branch` (default `main`),
    the same base `add-worktree` uses. Raises StatusError for an unknown
    name, a non-`standard` entry, or a repo that is not checked out. Used by
    work start's on-main mode and `run-merge` (`dispatch` decisions 25, 26)."""
    repos = {r["name"]: r for r in load_repos()}
    r = repos.get(name)
    if r is None:
        known = ", ".join(repos) or "(none)"
        raise StatusError(f"no repo named '{name}'. Registered: {known}")
    if r["type"] != "standard":
        raise StatusError(f"'{name}' is a {r['type']} entry, not a `type: standard` repo")
    d = WORKSPACE_ROOT / str(r["path"]).strip("/")
    # Worktree-safe test: a worktree's .git is a file.
    if not (d / ".git").exists():
        raise StatusError(f"'{name}' is not checked out at {r['path']}. "
                          "Run `make bootstrap` first")
    return d, r["branch"]


def checkout_refusal(d, branch):
    """Why checkout `d` is not clean and on `branch`, or None if it is.

    Clean means `git status --porcelain` prints nothing: no uncommitted change
    and no untracked file that is not ignored, the rule `remove-worktree` uses."""
    porcelain = git(["status", "--porcelain"], cwd=d, check=False)
    if porcelain.returncode != 0:
        return f"`git status` failed in {d}: {porcelain.stderr.strip()}"
    if porcelain.stdout.strip():
        n = len(porcelain.stdout.strip().splitlines())
        return f"{d} is dirty: {n} uncommitted or untracked file(s)"
    head = git(["symbolic-ref", "-q", "--short", "HEAD"], cwd=d, check=False).stdout.strip()
    if head != branch:
        on = f"on '{head}'" if head else "on a detached HEAD"
        return f"{d} is {on}, not on its default branch '{branch}'"
    return None


# ---------------------------------------------------------------------------
# Pending work — the shared detector
#
# ONE implementation, two callers with different severities:
#
#   status.py     reports it. "Did I forget to push?" — the question a working
#                 tree cannot answer, because a repo you committed but never
#                 pushed looks perfectly clean to `git status`.
#   delete-repo   refuses on it. Removing a checkout destroys anything that
#                 exists only there.
#
# They must never disagree. A second copy of this logic — in bash, say — is how
# you get "status says clean" and "delete-repo refuses" in the same minute.
# ---------------------------------------------------------------------------

# A repo with NO remotes at all is a different animal from a repo whose branch
# forgot its upstream: the first is local by design, the second is work you meant
# to push. status.py ignores LOCAL_ONLY; delete-repo blocks on it, because
# "exists nowhere else" is exactly what makes a deletion unrecoverable.
LOCAL_ONLY = "local-only"


def no_upstream_message(branch):
    """The message of a `no-upstream` finding. One home, so a reader that
    reclassifies one (status.py's run-branch note) matches it exactly."""
    return f"unpushed — branch '{branch}' has no upstream"


def pending_findings(d):
    """Everything about checkout `d` that is not safely on a remote.

    Returns a list of (kind, message). Kinds: dirty, stashed, ahead,
    no-upstream, detached, local-only. Messages are human-facing and are the
    strings delete-repo prints, so they read as refusal reasons.
    """
    findings = []

    porcelain = git(["status", "--porcelain"], cwd=d, check=False).stdout.strip()
    if porcelain:
        n = len(porcelain.splitlines())
        findings.append(("dirty", f"dirty — {n} uncommitted or untracked file(s)"))

    stashes = git(["stash", "list"], cwd=d, check=False).stdout.strip()
    if stashes:
        n = len(stashes.splitlines())
        findings.append(("stashed",
                         f"stashed — {n} stash entr{'y' if n == 1 else 'ies'} "
                         f"exist{'s' if n == 1 else ''} only in this checkout"))

    has_remote = bool(git(["remote"], cwd=d, check=False).stdout.strip())

    branches = [b.strip() for b in git(
        ["for-each-ref", "--format=%(refname:short)", "refs/heads/"], cwd=d, check=False
    ).stdout.splitlines() if b.strip()]

    for b in branches:
        up = git(["rev-parse", "--abbrev-ref", f"{b}@{{upstream}}"], cwd=d, check=False)
        if up.returncode != 0 or not up.stdout.strip():
            kind = "no-upstream" if has_remote else LOCAL_ONLY
            findings.append((kind, no_upstream_message(b)))
            continue
        ahead = git(["rev-list", "--count", f"{up.stdout.strip()}..{b}"],
                    cwd=d, check=False).stdout.strip()
        if ahead and ahead != "0":
            findings.append(("ahead",
                             f"unpushed — branch '{b}' is {ahead} commit(s) ahead of "
                             f"{up.stdout.strip()}"))

    # Detached HEAD: commits reachable only from here are just as lost.
    if git(["symbolic-ref", "-q", "HEAD"], cwd=d, check=False).returncode != 0:
        if not git(["branch", "-r", "--contains", "HEAD"], cwd=d, check=False).stdout.strip():
            findings.append(("detached", "unpushed — detached HEAD is on no remote branch"))

    return findings


def author_args(authors):
    """`--author` flags. git ORs repeated --author, which is what we want for a
    developer who commits under more than one email."""
    return [f"--author={a}" for a in authors]


def head_commit(d):
    return git(["rev-parse", "HEAD"], cwd=d, check=False).stdout.strip()


# ASCII control chars as git-log delimiters. Commit bodies are multi-line, so
# "%s%n%b" is unparseable across records; these never occur in real text.
_RECORD_SEP = "\x1e"
_UNIT_SEP = "\x1f"


def _parse_message(raw):
    """Split a raw commit message into (title, context, impact, body).

    Parsing the raw message ourselves rather than leaning on git's %s/%b is
    deliberate: git treats the whole first paragraph as the subject, so a commit
    written WITHOUT a blank line after the title would swallow [Context]/[Impact]
    into %s and leave %b empty.
    """
    lines = raw.splitlines()
    title = ""
    rest_start = 0
    for i, ln in enumerate(lines):
        if ln.strip():
            title = ln.strip()
            rest_start = i + 1
            break
    context_lines, impact_lines = [], []
    current = None
    for raw_line in lines[rest_start:]:
        line = raw_line.strip()
        low = line.lower()
        if low.startswith("- [context]:"):
            current = context_lines
            current.append(line.split(":", 1)[1].strip())
        elif low.startswith("- [impact]:"):
            current = impact_lines
            current.append(line.split(":", 1)[1].strip())
        elif not line:
            current = None
        elif current is not None:
            current.append(line)
    return (
        title,
        " ".join(p for p in context_lines if p).strip(),
        " ".join(p for p in impact_lines if p).strip(),
        raw.strip("\n"),
    )


def git_telemetry(d, rev_range, authors):
    """Author-scoped commit telemetry for `rev_range`, newest first.

    Reads the structured commit schema each tracked repo is held to:
        <domain>(<scope>): <high-level functional summary>
        - [Context]: why this was done / what was learned
        - [Impact]: how it alters the project or system behavior
    """
    fmt = f"{_RECORD_SEP}%h{_UNIT_SEP}%B"
    out = git(["log", f"--pretty=format:{fmt}", *author_args(authors), rev_range],
              cwd=d, check=False).stdout
    commits = []
    for record in out.split(_RECORD_SEP):
        if not record.strip():
            continue
        parts = record.split(_UNIT_SEP, 1)
        title, context, impact, body = _parse_message(parts[1] if len(parts) > 1 else "")
        commits.append({
            "hash": parts[0].strip(),
            "title": title,
            "context": context,
            "impact": impact,
            "body": body,
        })
    return commits


def author_file_stat(d, rev_range, authors):
    """Per-file +/- totals across the author's commits in `rev_range`.

    `git diff --stat <range>` cannot be author-filtered — it would report every
    developer's changes — so the numbers are summed from `git log --numstat`
    over the author's commits only.
    """
    out = git(["log", "--numstat", "--pretty=format:", *author_args(authors), rev_range],
              cwd=d, check=False).stdout
    files = {}
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) != 3:
            continue
        added, removed, path = parts
        if added == "-" or removed == "-":       # binary file
            continue
        a, r = files.get(path, (0, 0))
        files[path] = (a + int(added), r + int(removed))
    if not files:
        return ""
    rows = sorted(files.items(), key=lambda kv: -(kv[1][0] + kv[1][1]))
    width = max(len(p) for p, _ in rows)
    lines = [f" {p.ljust(width)} | {a + r:>4} +{a} -{r}" for p, (a, r) in rows]
    total_a = sum(a for _, (a, _) in rows)
    total_r = sum(r for _, (_, r) in rows)
    n = len(rows)
    lines.append(f" {n} file{'' if n == 1 else 's'} changed, "
                 f"{total_a} insertion{'' if total_a == 1 else 's'}(+), "
                 f"{total_r} deletion{'' if total_r == 1 else 's'}(-)")
    return "\n".join(lines)


def days_between(iso_a, iso_b):
    return (_date.fromisoformat(iso_b) - _date.fromisoformat(iso_a)).days


def format_telemetry(commits):
    """Render git_telemetry() output for a human or an LLM prompt."""
    if not commits:
        return "(none)"
    blocks = []
    for c in commits:
        lines = [f"- {c['hash']} {c['title']}"]
        if c["context"]:
            lines.append(f"    [Context]: {c['context']}")
        if c["impact"]:
            lines.append(f"    [Impact]: {c['impact']}")
        blocks.append("\n".join(lines))
    return "\n".join(blocks)


# ---------------------------------------------------------------------------
# The report
# ---------------------------------------------------------------------------
def gather_report(today=None, since=None, authors=None):
    """One dict per enabled repo, in repos.yml order.

    status ∈ {ACTIVE, INACTIVE, INACTIVE_SUPPRESSED, UNAVAILABLE}

    ACTIVE means "this developer committed here in the window" — not "the repo
    moved". A repo advanced entirely by a teammate has nothing to say in *your*
    author-scoped rollup, so it reads as INACTIVE for you while state.json still
    tracks the real HEAD, keeping the window correct for the next run.

    The window is the durable `last_commit..HEAD` from state.json, which
    preserves catch-up after a missed day. `since` (e.g. "24 hours ago") is an
    ad-hoc override that ignores state entirely.
    """
    today = today or _date.today().isoformat()
    authors = authors or git_authors()
    state = load_state()
    out = []
    for r in enabled_repos():
        name = r["name"]
        s = state.get(name, {})
        last = s.get("last_commit") or EMPTY_TREE
        last_act = s.get("last_activity_date")
        entry = {
            "name": name,
            "path": r["path"],
            "url": r["url"],
            "priority": r["priority"],
            "status": None,
            "last_commit": last,
            "head": None,
            "last_activity_date": last_act,
            "days_inactive": days_between(last_act, today) if last_act else None,
            "commit_telemetry": None,
            "file_stat": None,
            "commit_list": None,
            "report_inactivity": r["report_inactivity"],
        }
        d = repo_dir(r)
        if d is None:
            entry["status"] = "UNAVAILABLE"
            out.append(entry)
            continue
        entry["head"] = head_commit(d)
        if since:
            base = git(["rev-list", "-1", f"--before={since}", "HEAD"],
                       cwd=d, check=False).stdout.strip() or EMPTY_TREE
            rev_range = f"{base}..HEAD"
        else:
            rev_range = f"{last}..HEAD"
        telemetry = git_telemetry(d, rev_range, authors)
        if not telemetry:
            entry["status"] = "INACTIVE" if r["report_inactivity"] else "INACTIVE_SUPPRESSED"
        else:
            entry["status"] = "ACTIVE"
            entry["commit_telemetry"] = telemetry
            entry["file_stat"] = author_file_stat(d, rev_range, authors)
            entry["commit_list"] = git(
                ["log", "--oneline", *author_args(authors), rev_range], cwd=d, check=False
            ).stdout
        out.append(entry)
    return out


def advance_state(today=None):
    """Move each repo's window forward to its current HEAD.

    HEAD is stored unfiltered even though the report is author-scoped: the
    window must not re-offer a teammate's commits tomorrow just because they
    were not yours today.
    """
    today = today or _date.today().isoformat()
    state = load_state()
    for r in enabled_repos():
        d = repo_dir(r)
        if d is None:
            continue
        head = head_commit(d)
        prev = state.get(r["name"], {})
        moved = prev.get("last_commit") != head
        state[r["name"]] = {
            "last_commit": head,
            "last_synced": today,
            "last_activity_date": today if moved else prev.get("last_activity_date"),
        }
    save_state(state)
    return state
