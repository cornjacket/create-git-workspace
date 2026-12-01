#!/usr/bin/env bash
# run-tests.sh — acceptance harness for create-git-workspace.
#
# Everything runs against throwaway targets in the gitignored sandbox/ — never a
# real repo. The headline assertion is ZERO-DIFF REGENERATION: update.sh over an
# already-current workspace must leave `git diff` empty, with no --force.
#
#   ./tests/run-tests.sh            run the local suite, wipe sandbox/ after
#   ./tests/run-tests.sh --keep     leave sandbox/ in place for inspection
#   ./tests/run-tests.sh --remote   also run the GitHub round-trip (network;
#                                   needs the ../git-workspace-test fixture)
#   ./tests/run-tests.sh --live     also start one real `claude -p` child
#                                   (network; spends tokens; dispatch 002)
#
# Assertions never abort the run — every test executes and the summary reports
# the total. A failing harness should tell you everything that broke at once.
set -uo pipefail

GEN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SANDBOX="$GEN_ROOT/sandbox"
TEST_AUTHOR="test@example.invalid"

# The status gate can verify the routine's real `sources` over the network. A
# test workspace's routine_url is a fixture (`trig_TEST`), so leaving that on
# would spend a `claude -p` call per status invocation to slowly discover a
# trigger that does not exist. The verifier is exercised deliberately, against
# saved payloads, in `test_routine_sync`.
export WORKSPACE_NO_VERIFY=1
# A caller inside `make` (a child started with `make start-work ARGS=…` from
# before decision 30, or `make test`) exports its make variables. The suite's
# own `make runs` would then read the caller's ARGS and RUN, not its own:
# MAKEFLAGS carries them as command-line overrides. Start from none.
unset MAKEFLAGS MAKELEVEL MFLAGS MAKEOVERRIDES ARGS RUN FILE

KEEP=0
RUN_REMOTE=0
RUN_LIVE=0
for arg in "$@"; do
  case "$arg" in
    --keep)   KEEP=1 ;;
    --remote) RUN_REMOTE=1 ;;
    --live)   RUN_LIVE=1 ;;
    -h|--help) sed -n '2,16p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

# The files THIS generator emits. Update deliberately when a task adds one — a
# surprise here means the generator started emitting something unplanned.
#
# Deliberately excludes the delegated task-system (.workspace/project/, .claude/) and the
# routine-owned deliverables: those sets are owned by the vendored generator and
# the daily run, so pinning their exact paths here would make an upstream
# re-vendor look like a regression in our tree. `ours()` filters them out and
# test_task_system asserts them by contract instead.
EXPECTED_TRACKED="\
.github/workflows/auto-merge-status.yml
.github/workflows/claude.yml
.gitignore
.workspace/config.yml
.workspace/daily-plans/_workspace/daily-plan.md
.workspace/prompts/per-repo.md
.workspace/prompts/polish.md
.workspace/repos.yml
.workspace/scripts/_instructions_lib.py
.workspace/scripts/_repos_edit.py
.workspace/scripts/_runs_lib.py
.workspace/scripts/_runs_reader.py
.workspace/scripts/_runs_tokens.py
.workspace/scripts/_status_lib.py
.workspace/scripts/add-repo.py
.workspace/scripts/add-worktree.py
.workspace/scripts/aggregate-plans.py
.workspace/scripts/bootstrap.sh
.workspace/scripts/daily.sh
.workspace/scripts/delete-repo.py
.workspace/scripts/guard.sh
.workspace/scripts/inject-kernel.py
.workspace/scripts/install-hooks.sh
.workspace/scripts/lib.sh
.workspace/scripts/mute-repo.py
.workspace/scripts/new-work.py
.workspace/scripts/parent-instructions.py
.workspace/scripts/pull.sh
.workspace/scripts/remove-worktree.py
.workspace/scripts/render-readme.py
.workspace/scripts/replan.sh
.workspace/scripts/routine-registered.py
.workspace/scripts/routine-sync.py
.workspace/scripts/run-end.py
.workspace/scripts/run-merge.py
.workspace/scripts/run-reply.py
.workspace/scripts/run-stop.py
.workspace/scripts/run-turn.py
.workspace/scripts/run.py
.workspace/scripts/runs-alert.py
.workspace/scripts/runs-clean.py
.workspace/scripts/runs.py
.workspace/scripts/start-work.py
.workspace/scripts/status.py
.workspace/scripts/sync.py
.workspace/status-guide.md
.workspace/templates/commit-kernel.md
CLAUDE.md
Makefile
README.md"

# ---------------------------------------------------------------------------
# Assertions
# ---------------------------------------------------------------------------
if [ -t 1 ]; then G=$'\033[32m'; R=$'\033[31m'; Y=$'\033[33m'; B=$'\033[1m'; D=$'\033[2m'; X=$'\033[0m'
else G=""; R=""; Y=""; B=""; D=""; X=""; fi

PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS+1)); printf "  ${G}✓${X} %s\n" "$1"; }
bad()  { FAIL=$((FAIL+1)); printf "  ${R}✗ %s${X}\n" "$1"; [ $# -gt 1 ] && printf "      ${D}%s${X}\n" "$2"; }
skip() { SKIP=$((SKIP+1)); printf "  ${Y}–${X} %s ${D}(skipped: %s)${X}\n" "$1" "$2"; }
section() { printf "\n${B}%s${X}\n" "$1"; }

assert_empty()   { if [ -z "$2" ]; then ok "$1"; else bad "$1" "expected empty, got: $2"; fi; }
assert_eq()      { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$2], got [$3]"; fi; }
assert_file()    { if [ -e "$2" ]; then ok "$1"; else bad "$1" "missing file: $2"; fi; }
assert_no_file() { if [ ! -e "$2" ]; then ok "$1"; else bad "$1" "file should not exist: $2"; fi; }
assert_exec()    { if [ -x "$2" ]; then ok "$1"; else bad "$1" "not executable: $2"; fi; }
# `--` matters: a pattern starting with '-' would otherwise be read as an option.
assert_grep()    { if grep -qE -- "$2" "$3" 2>/dev/null; then ok "$1"; else bad "$1" "pattern not found in $3: $2"; fi; }
assert_no_grep() { if grep -qE -- "$2" "$3" 2>/dev/null; then bad "$1" "pattern SHOULD be absent from $3: $2"; else ok "$1"; fi; }
# assert_fails — the command must exit non-zero (used for the refusal paths).
assert_fails()   { local l=$1; shift; if "$@" >/dev/null 2>&1; then bad "$l" "command unexpectedly succeeded: $*"; else ok "$l"; fi; }
# assert_succeeds — the mirror. Needed because "exits 0" is itself a contract in
# places: a verb that refuses a legitimate target is as wrong as one that
# accepts a bad one.
assert_succeeds() { local l=$1; shift; if "$@" >/dev/null 2>&1; then ok "$l"; else bad "$l" "command unexpectedly failed: $*"; fi; }

ws_clean() { # a workspace with no diff AND no untracked/modified files
  [ -z "$(git -C "$1" status --porcelain 2>/dev/null)" ]
}

# The suite runs on both macOS and Linux CI, so no BSD-only idioms.
# `sed -i ''` is a syntax error under GNU sed, and `shasum` is not guaranteed.
file_hash() {
  if command -v shasum >/dev/null 2>&1; then shasum "$1" | cut -d' ' -f1
  elif command -v sha1sum >/dev/null 2>&1; then sha1sum "$1" | cut -d' ' -f1
  else cksum "$1" | cut -d' ' -f1
  fi
}

subst_in_file() { # subst_in_file <file> <literal-from> <literal-to>
  python3 - "$@" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
p.write_text(p.read_text().replace(sys.argv[2], sys.argv[3]))
PY
}

# ours <ws> — tracked files this generator owns, excluding the delegated
# task-system and the routine-owned deliverables.
ours() {
  git -C "$1" ls-files \
    | grep -v -E '^(\.workspace/project/|\.claude/|summary\.md$|daily-plan-summary\.md$)'
}

allow_open_runs() { # allow_open_runs <ws> <n>: raise run_max_open (dispatch 010) before the fixture commit
  printf 'run_max_open: %s\n' "$2" >> "$1/.workspace/config.yml"
}

new_ws() { # new_ws <name> [extra setup.sh args...] -> path on stdout
  local name=$1; shift
  local d="$SANDBOX/$name"
  rm -rf "$d"
  "$GEN_ROOT/setup.sh" "$d" --name "$name" --author "$TEST_AUTHOR" "$@" >/dev/null 2>&1
  printf '%s\n' "$d"
}

# ---------------------------------------------------------------------------
# 1. Emitted tree + allowlist
# ---------------------------------------------------------------------------
test_emitted_tree() {
  section "1. Emitted tree and allowlist"
  local ws; ws=$(new_ws ws-tree)

  assert_eq "tracked file set is exactly the emitted tree" \
    "$EXPECTED_TRACKED" "$(ours "$ws")"
  assert_empty "nothing is left untracked by the allowlist" "$(git -C "$ws" status --porcelain)"

  assert_file "hidden control plane exists"      "$ws/.workspace"
  assert_exec "scripts are executable"           "$ws/.workspace/scripts/status.py"
  assert_grep "allowlist ignores the root"       '^/\*$' "$ws/.gitignore"
  assert_grep "allowlist un-ignores .workspace/" '^!/\.workspace/$' "$ws/.gitignore"
  assert_no_grep "no placeholders survive in CLAUDE.md" '\{\{' "$ws/CLAUDE.md"
  assert_no_grep "no placeholders survive in README"    '\{\{' "$ws/README.md"
  assert_grep "config.yml carries the author"     "$TEST_AUTHOR" "$ws/.workspace/config.yml"

  # A child checkout must be invisible to the wrapper's index.
  mkdir -p "$ws/childrepo" && git -C "$ws/childrepo" init -q
  echo hi > "$ws/childrepo/f.txt"
  git -C "$ws/childrepo" add -A
  git -C "$ws/childrepo" -c user.email=t@t -c user.name=t commit -qm init
  git -C "$ws" add -A 2>/dev/null
  assert_empty "child repo stays out of the wrapper index" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 2. The generated scripts work (WORKSPACE_ROOT resolves two levels up)
# ---------------------------------------------------------------------------
test_generated_scripts() {
  section "2. Generated scripts resolve their workspace root"
  local ws; ws=$(new_ws ws-scripts)
  mkdir -p "$ws/childrepo" && git -C "$ws/childrepo" init -q
  echo hi > "$ws/childrepo/f.txt"
  git -C "$ws/childrepo" add -A
  git -C "$ws/childrepo" -c user.email=t@t -c user.name=t commit -qm init
  cat > "$ws/.workspace/repos.yml" <<'YML'
repos:
  - name: childrepo
    path: childrepo
    type: standard
    branch: main
    url: https://example.invalid/childrepo.git
    routine_registered: true
YML
  # `routine_registered: true` above is load-bearing: without it the repo is in
  # the manifest but not in the routine's `sources`, which status correctly
  # reports as pending. 8p covers that gate; here it must be out of the way.
  #
  # The workspace is a row in its own report, so its edits must be committed or
  # the sweep correctly calls them pending.
  git -C "$ws" add -A; git -C "$ws" commit -qm "register childrepo"

  # Run from an unrelated cwd: the scripts must not depend on the caller's pwd.
  local out rc
  out=$(cd / && "$ws/.workspace/scripts/status.py" 2>&1); rc=$?
  assert_eq "status exits 0 when nothing is pending" "0" "$rc"
  case "$out" in
    *childrepo*clean*) ok "status reports the child clean" ;;
    *) bad "status reports the child clean" "$out" ;;
  esac
  case "$out" in
    *"(this workspace)"*) ok "the workspace itself is a row" ;;
    *) bad "the workspace itself is a row" "$out" ;;
  esac

  echo dirty > "$ws/childrepo/f.txt"
  (cd / && "$ws/.workspace/scripts/status.py" >/dev/null 2>&1)
  assert_eq "status exits non-zero when a child is dirty" "1" "$?"

  out=$(cd / && "$ws/.workspace/scripts/guard.sh" 2>&1); rc=$?
  assert_eq "guard.sh passes on a clean wrapper index" "0" "$rc"
}

# ---------------------------------------------------------------------------
# 3. ZERO-DIFF REGENERATION — the headline invariant
# ---------------------------------------------------------------------------
test_zero_diff() {
  section "3. Zero-diff regeneration (the headline test)"
  local ws; ws=$(new_ws ws-zero)

  assert_empty "setup.sh leaves a committed, clean workspace" "$(git -C "$ws" status --porcelain)"

  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_empty "update.sh over a current workspace: git diff empty" "$(git -C "$ws" diff)"
  assert_empty "update.sh over a current workspace: nothing modified/untracked" "$(git -C "$ws" status --porcelain)"

  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_empty "repeated updates stay at zero diff" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 4. Machinery is overwritten; stale machinery is pruned
# ---------------------------------------------------------------------------
test_machinery() {
  section "4. Machinery: restored and pruned"
  local ws; ws=$(new_ws ws-machinery)

  echo 'echo VANDALIZED' >> "$ws/.workspace/scripts/status.py"
  echo '#!/bin/sh' > "$ws/.workspace/scripts/retired.sh"
  echo '# vandalized' >> "$ws/Makefile"
  git -C "$ws" add -A
  git -C "$ws" commit -qm "vandalize machinery"

  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_no_grep "vandalized status.sh is restored" 'VANDALIZED' "$ws/.workspace/scripts/status.py"
  assert_no_grep "vandalized Makefile is restored"  'vandalized' "$ws/Makefile"
  assert_no_file "a script dropped from the template is pruned" "$ws/.workspace/scripts/retired.sh"

  git -C "$ws" add -A
  git -C "$ws" commit -qm restore
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_empty "and it settles back to zero diff" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 5. Content and runtime are never touched
# ---------------------------------------------------------------------------
test_content_and_runtime() {
  section "5. Content is never overwritten; runtime is never touched"
  local ws; ws=$(new_ws ws-content)

  echo "# hand-written note" >> "$ws/.workspace/repos.yml"
  echo "My own house rule." >> "$ws/README.md"
  printf '\n## My directives\n\nNever push on Fridays.\n' >> "$ws/CLAUDE.md"
  printf 'name: %s\ngit_author:\n  - me@real.example\ngenerator_version: 0.1.0\n' "ws-content" \
    > "$ws/.workspace/config.yml"
  mkdir -p "$ws/.workspace/state"
  echo '{"seen":"abc123"}' > "$ws/.workspace/state/state.json"
  echo '# routine-owned summary' > "$ws/summary.md"

  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1

  assert_grep "repos.yml edit survives"          '# hand-written note'   "$ws/.workspace/repos.yml"
  assert_grep "README edit survives"             'My own house rule\.'   "$ws/README.md"
  assert_grep "user CLAUDE.md directives survive" 'Never push on Fridays' "$ws/CLAUDE.md"
  assert_grep "config.yml git_author survives"   'me@real\.example'      "$ws/.workspace/config.yml"
  assert_grep "runtime state.json untouched"     'abc123'                "$ws/.workspace/state/state.json"
  assert_grep "runtime summary.md untouched"     'routine-owned summary' "$ws/summary.md"

  # A content slot introduced by a newer generator version must reach a workspace
  # that already exists — "never overwrite" is not "never create". Only setup.sh
  # seeds, and setup.sh refuses to run on a live workspace, so without this an
  # upgraded workspace could never gain a new content file.
  rm -rf "$ws/.workspace/daily-plans"
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_file "a MISSING content slot is back-filled on update" \
    "$ws/.workspace/daily-plans/_workspace/daily-plan.md"
  assert_grep "...while existing content is still not overwritten" \
    '# hand-written note' "$ws/.workspace/repos.yml"
}

# ---------------------------------------------------------------------------
# 6. CLAUDE.md injection — three paths, four malformed shapes
# ---------------------------------------------------------------------------
test_claude_md() {
  section "6. CLAUDE.md marker-block injection"
  local d out

  # create
  d=$(new_ws ws-claude-create)
  assert_grep "no file -> created from template" '<!-- git-workspace:begin' "$d/CLAUDE.md"
  assert_grep "title carries the workspace name" '^# CLAUDE.md — ws-claude-create$' "$d/CLAUDE.md"
  # Inside the block too — the append path emits ONLY the block, so a name that
  # appears just in the title would vanish for a user who brought their own file.
  assert_grep "block substitutes the name"       '\(`ws-claude-create`\)'  "$d/CLAUDE.md"
  assert_grep "block carries a version echo"     'create-git-workspace v'  "$d/CLAUDE.md"
  # The cross-repo announcement rule is KERNEL, not guide material: by the time
  # an on-demand doc loads, the unannounced write has already happened.
  assert_grep "block requires cross-repo work to be announced" \
    'Name the repo before you touch it' "$d/CLAUDE.md"
  assert_grep "...with the tag format spelled out" \
    '\[<workspace>/<repo>\]' "$d/CLAUDE.md"
  # The reply-format rule (dogfood 36) applies to every reply, so it is kernel too.
  assert_grep "block carries the reply-format rule" \
    '\*\*Reply format\.\*\*' "$d/CLAUDE.md"
  assert_grep "...with the topic-label form" \
    'dispatch-1' "$d/CLAUDE.md"
  # With several repos in flight, each topic heading names its repo (dogfood 36.3).
  assert_grep "...with the repo in each topic heading" \
    '## \[<repo>\] \[<topic>\]' "$d/CLAUDE.md"
  assert_grep "...and the repo after each attention item's label" \
    '\*\*push-21 \(ws-claude-create\):\*\*' "$d/CLAUDE.md"
  # An approval names every action it asks for (dispatch decision 34).
  assert_grep "...and an approval item names each action: merge-and-push-N" \
    'names every action it asks for: `merge-and-push-N`' "$d/CLAUDE.md"
  assert_grep "...merge-N and push-N" '`merge-N` \(merge and end only\), `push-N` \(push only\)' "$d/CLAUDE.md"
  # The cross-repo rationale moved to the guide; the kernel points at it.
  assert_grep "guide explains cross-repo tagging" \
    '^## 9\. Working across repos$' "$d/.workspace/status-guide.md"

  # replace — a stale block is swapped, surrounding text preserved
  d="$SANDBOX/ws-claude-replace"; rm -rf "$d"; mkdir -p "$d"
  printf '# Mine\n\nABOVE\n\n<!-- git-workspace:begin x -->\nSTALE\n<!-- git-workspace:end -->\n\nBELOW\n' > "$d/CLAUDE.md"
  "$GEN_ROOT/setup.sh" "$d" --name wsclaude --author "$TEST_AUTHOR" --no-commit >/dev/null 2>&1
  assert_no_grep "stale block content is gone" 'STALE' "$d/CLAUDE.md"
  assert_grep "text above the block preserved" '^ABOVE$' "$d/CLAUDE.md"
  assert_grep "text below the block preserved" '^BELOW$' "$d/CLAUDE.md"

  # append — user's own file, no markers
  d="$SANDBOX/ws-claude-append"; rm -rf "$d"; mkdir -p "$d"
  printf '# Mine\nNo trailing newline.' > "$d/CLAUDE.md"   # deliberately unterminated
  "$GEN_ROOT/setup.sh" "$d" --name wsclaude --author "$TEST_AUTHOR" --no-commit >/dev/null 2>&1
  assert_eq   "user content stays first"   "# Mine" "$(head -1 "$d/CLAUDE.md")"
  assert_grep "block appended at the end"  '<!-- git-workspace:end -->' "$d/CLAUDE.md"
  local before after
  before=$(file_hash "$d/CLAUDE.md")
  "$GEN_ROOT/setup.sh" "$d" --name wsclaude --author "$TEST_AUTHOR" --no-commit --force >/dev/null 2>&1
  after=$(file_hash "$d/CLAUDE.md")
  assert_eq "re-injection is byte-identical (idempotent)" "$before" "$after"

  # malformed — must abort AND leave the file untouched
  local label body
  for case in \
    "begin marker with no end:# Mine\n<!-- git-workspace:begin x -->\nhalf\n" \
    "end marker with no begin:# Mine\n<!-- git-workspace:end -->\n" \
    "end marker before begin:# Mine\n<!-- git-workspace:end -->\nb\n<!-- git-workspace:begin x -->\n" \
    "duplicated managed block:<!-- git-workspace:begin a -->\nA\n<!-- git-workspace:end -->\n<!-- git-workspace:begin b -->\nB\n<!-- git-workspace:end -->\n"
  do
    label=${case%%:*}; body=${case#*:}
    d="$SANDBOX/ws-claude-bad"; rm -rf "$d"; mkdir -p "$d"
    printf '%b' "$body" > "$d/CLAUDE.md"
    before=$(file_hash "$d/CLAUDE.md")
    if "$GEN_ROOT/setup.sh" "$d" --name wsclaude --author "$TEST_AUTHOR" --no-commit >/dev/null 2>&1; then
      bad "$label -> aborts" "setup.sh succeeded on a malformed CLAUDE.md"
    else
      after=$(file_hash "$d/CLAUDE.md")
      assert_eq "$label -> aborts, file untouched" "$before" "$after"
    fi
  done
}

# ---------------------------------------------------------------------------
# 7. Generator version propagates, then settles
# ---------------------------------------------------------------------------
test_version_stamp() {
  section "7. Generator version stamp"
  # Work from a COPY of the generator so bumping VERSION never dirties the repo.
  local gen="$SANDBOX/gen-copy"
  rm -rf "$gen"; mkdir -p "$gen"
  cp -R "$GEN_ROOT/template" "$GEN_ROOT/lib" "$GEN_ROOT/vendor" \
        "$GEN_ROOT/setup.sh" "$GEN_ROOT/update.sh" "$GEN_ROOT/VERSION" "$gen/"

  local ws="$SANDBOX/ws-version"; rm -rf "$ws"
  "$gen/setup.sh" "$ws" --name ws-version --author "$TEST_AUTHOR" >/dev/null 2>&1
  assert_grep "config.yml stamped at setup" 'generator_version: 0\.1\.0' "$ws/.workspace/config.yml"

  echo "9.9.9" > "$gen/VERSION"
  "$gen/update.sh" "$ws" >/dev/null 2>&1
  assert_grep "config.yml key follows the bump"  'generator_version: 9\.9\.9' "$ws/.workspace/config.yml"
  assert_grep "CLAUDE.md echo follows the bump"  'create-git-workspace v9\.9\.9' "$ws/CLAUDE.md"
  assert_eq   "the bump moves exactly 2 files" "2" \
    "$(git -C "$ws" diff --name-only | wc -l | tr -d ' ')"

  git -C "$ws" add -A; git -C "$ws" commit -qm bump
  "$gen/update.sh" "$ws" >/dev/null 2>&1
  assert_empty "and then settles to zero diff" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 8. Refusals and safety rails
# ---------------------------------------------------------------------------
test_refusals() {
  section "8. Refusals and safety rails"
  local ws; ws=$(new_ws ws-refuse)

  assert_fails "setup.sh refuses an existing workspace without --force" \
    "$GEN_ROOT/setup.sh" "$ws" --author "$TEST_AUTHOR"
  assert_empty "...and changes nothing when it refuses" "$(git -C "$ws" status --porcelain)"

  mkdir -p "$SANDBOX/not-a-ws"
  assert_fails "update.sh refuses a non-workspace directory" "$GEN_ROOT/update.sh" "$SANDBOX/not-a-ws"
  assert_fails "update.sh refuses a missing directory"       "$GEN_ROOT/update.sh" "$SANDBOX/nope"

  rm -rf "$SANDBOX/ws-badname"
  assert_fails "setup.sh rejects an invalid workspace name" \
    "$GEN_ROOT/setup.sh" "$SANDBOX/ws-badname" --name 'bad name/x'
  assert_no_file "...and leaves no stray directory behind" "$SANDBOX/ws-badname"

  # --no-status was removed in 018 (status IS the workspace layer, not an opt-in).
  # A flag that prints "skipped" and installs the subsystem anyway is worse than
  # no flag, so the removal is pinned: it must ERROR, not be silently ignored.
  rm -rf "$SANDBOX/ws-nostatus"
  assert_fails "setup.sh rejects the removed --no-status flag" \
    "$GEN_ROOT/setup.sh" "$SANDBOX/ws-nostatus" --name ws-nostatus --no-status
  assert_no_file "...and stamps nothing when it does" "$SANDBOX/ws-nostatus"
  local help="$SANDBOX/setup-help.txt"
  "$GEN_ROOT/setup.sh" --help > "$help" 2>&1
  assert_no_grep "--no-status is gone from the usage text" '\-\-no-status' "$help"
  assert_grep    "...while --no-tasks, which IS honored, remains" '\-\-no-tasks' "$help"

  # A rename must not rewrite the workspace name: it comes from config.yml.
  local renamed="$SANDBOX/ws-renamed"
  rm -rf "$renamed"; mv "$ws" "$renamed"
  "$GEN_ROOT/update.sh" "$renamed" >/dev/null 2>&1
  assert_grep "name survives a directory rename" '^# CLAUDE.md — ws-refuse$' "$renamed/CLAUDE.md"
  assert_empty "...and the rename produces no diff" "$(git -C "$renamed" status --porcelain)"

  # No git identity and no --author: stage, but never write a placeholder author
  # into history.
  local home; home=$(mktemp -d)
  rm -rf "$SANDBOX/ws-noident"
  env HOME="$home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
    "$GEN_ROOT/setup.sh" "$SANDBOX/ws-noident" --name ws-noident >/dev/null 2>&1
  assert_fails "no git identity -> no commit is created" \
    git -C "$SANDBOX/ws-noident" rev-parse HEAD
  assert_grep "...and config.yml carries the loud placeholder" \
    'CHANGEME@example\.invalid' "$SANDBOX/ws-noident/.workspace/config.yml"
  rm -rf "$home"
}

# ---------------------------------------------------------------------------
# 8b. Delegated task-system (vendored create-project-system)
# ---------------------------------------------------------------------------
test_task_system() {
  section "8b. Task-system (delegated to the vendored generator)"
  local ws; ws=$(new_ws ws-tasks)

  # Asserted by contract, not by exact file list: the vendored generator owns
  # which files it emits, so pinning them would turn a re-vendor into a failure.
  assert_file "project/ deliverable installed under .workspace" \
    "$ws/.workspace/project/README.md"
  assert_file "task mount is .workspace/project/tasks" \
    "$ws/.workspace/project/tasks/scripts/new-user-task.sh"
  assert_file "--with-status stamped .workspace/project/status" \
    "$ws/.workspace/project/status/README.md"
  assert_no_file "nothing lands on the workspace floor" "$ws/project"
  assert_file "--with-skill stamped the skill"      "$ws/.claude/skills/task-system/SKILL.md"
  assert_empty "the allowlist tracks all of it (nothing untracked)" \
    "$(git -C "$ws" status --porcelain)"

  # The two kernels are distinct blocks and must coexist untouched.
  assert_grep "our managed block is present"        '<!-- git-workspace:begin' "$ws/CLAUDE.md"
  assert_grep "the task-system kernel is present"   '<!-- task-system:begin -->' "$ws/CLAUDE.md"
  assert_eq   "exactly one of our begin markers" "1" \
    "$(grep -c 'git-workspace:begin' "$ws/CLAUDE.md" | tr -d ' ')"
  assert_eq   "exactly one task-system begin marker" "1" \
    "$(grep -c 'task-system:begin' "$ws/CLAUDE.md" | tr -d ' ')"

  # A real task must survive regeneration — this is the delegated generator's
  # own content class, and update.sh must not disturb it.
  "$ws/.workspace/project/tasks/scripts/new-user-task.sh" --folder draft --name harness-task >/dev/null 2>&1
  local task_dir
  task_dir=$(find "$ws/.workspace/project/tasks/main/draft" -maxdepth 1 -type d -name "*harness-task*" | head -1)
  git -C "$ws" add -A; git -C "$ws" commit -qm "add a task"

  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_file  "a real task survives update.sh" "$task_dir"
  assert_empty "zero diff WITH the task-system installed" "$(git -C "$ws" status --porcelain)"
  assert_eq    "both kernels still exactly once after update" "1 1" \
    "$(grep -c 'git-workspace:begin' "$ws/CLAUDE.md" | tr -d ' ') $(grep -c 'task-system:begin' "$ws/CLAUDE.md" | tr -d ' ')"

  # --no-tasks must stay opted out: update.sh upgrades what is installed, it
  # never adds a subsystem the user declined.
  local nots; nots=$(new_ws ws-notasks --no-tasks)
  assert_no_file "--no-tasks installs no project/" "$nots/.workspace/project"
  "$GEN_ROOT/update.sh" "$nots" >/dev/null 2>&1
  assert_no_file "update.sh does not add it later" "$nots/.workspace/project"
  assert_empty   "...and stays at zero diff"       "$(git -C "$nots" status --porcelain)"

  # The mount moved from the root to .workspace/ (DESIGN §8.7). A workspace
  # stamped before that must NOT read as "opted out" — it gets the new mount and
  # is told the old one is still there. Content is never moved for it.
  local old out; old=$(new_ws ws-oldmount)
  mv "$old/.workspace/project" "$old/project"          # the pre-move layout
  out=$("$GEN_ROOT/update.sh" "$old" 2>&1 || true)
  assert_file "an old root mount is upgraded to the new one" \
    "$old/.workspace/project/tasks/scripts/new-user-task.sh"
  assert_grep "...and the stale root mount is called out" \
    'still mounted at the workspace root' <(printf '%s\n' "$out")
  assert_file "...with the old mount left untouched, never moved" \
    "$old/project/tasks/scripts/new-user-task.sh"
}

# ---------------------------------------------------------------------------
# 8c. Workspace plan — the triage area's forward-looking half
# ---------------------------------------------------------------------------
test_workspace_plan() {
  section "8c. Workspace plan (_workspace/daily-plan.md)"
  local ws; ws=$(new_ws ws-plan)
  local plan="$ws/.workspace/daily-plans/_workspace/daily-plan.md"

  assert_file "plan slot is seeded"        "$plan"
  assert_grep "seeded with a dated header" '^# Daily plan — [0-9]{4}-[0-9]{2}-[0-9]{2}$' "$plan"

  # Derived from task state, not invented.
  local ts="$ws/.workspace/project/tasks/scripts"
  "$ts/new-user-task.sh" --folder in-progress --name doing-now  >/dev/null 2>&1
  "$ts/new-user-task.sh" --folder backlog     --name queued-up  >/dev/null 2>&1
  "$ts/new-user-task.sh" --folder draft       --name homeless   >/dev/null 2>&1
  printf '\n- my own note\n' >> "$plan"
  git -C "$ws" add -A; git -C "$ws" commit -qm "tasks + a note"

  "$ws/.workspace/scripts/replan.sh" >/dev/null 2>&1
  assert_grep "in-progress task lands under In progress" 'doing-now' "$plan"
  assert_grep "backlog task lands under Next up"         'queued-up' "$plan"
  assert_grep "draft task lands under Triage"            'homeless'  "$plan"
  assert_grep "the human's Notes are preserved"          '- my own note' "$plan"

  # Draft-only: it writes the file and stops.
  assert_eq "replan stages nothing" "" "$(git -C "$ws" diff --cached --name-only)"
  assert_eq "replan commits nothing" "2" "$(git -C "$ws" rev-list --count HEAD)"

  # Idempotent, and the date is controllable.
  local before; before=$(file_hash "$plan")
  "$ws/.workspace/scripts/replan.sh" >/dev/null 2>&1
  assert_eq "a second replan changes nothing" "$before" "$(file_hash "$plan")"
  "$ws/.workspace/scripts/replan.sh" --date 2026-12-25 >/dev/null 2>&1
  assert_eq "--date sets the header" "# Daily plan — 2026-12-25" "$(head -1 "$plan")"
  assert_fails "an unparseable --date is rejected" \
    "$ws/.workspace/scripts/replan.sh" --date "next tuesday"

  # The plan is CONTENT: regeneration must not touch it.
  git -C "$ws" add -A; git -C "$ws" commit -qm replan
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_empty "update.sh leaves the plan alone" "$(git -C "$ws" status --porcelain)"

  # Without a task-system there is nothing to derive from — refuse, don't guess.
  local nots; nots=$(new_ws ws-plan-notasks --no-tasks)
  assert_file  "the plan is seeded even with --no-tasks" \
    "$nots/.workspace/daily-plans/_workspace/daily-plan.md"
  assert_fails "replan refuses with no task-system" "$nots/.workspace/scripts/replan.sh"
}

# ---------------------------------------------------------------------------
# 8d. Status subsystem — author-scoped telemetry, aggregation, state
# ---------------------------------------------------------------------------

# child_repo_with_commits <ws> — a child repo holding two commits by the test
# author and one by a teammate. The teammate's commit is the point: it must
# never appear in an author-scoped rollup.
child_repo_with_commits() {
  local ws=$1 d="$1/childrepo" i
  mkdir -p "$d"; git -C "$d" init -q
  for i in 1 2; do
    echo "line $i" >> "$d/f.txt"
    git -C "$d" add -A
    git -C "$d" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -q -m "feat(core): land change $i

- [Context]: exercise the telemetry parser.
- [Impact]: adds line $i to f.txt."
  done
  echo teammate >> "$d/g.txt"
  git -C "$d" add -A
  git -C "$d" -c user.email=other@example.invalid -c user.name=Other \
    commit -qm "chore(other): a teammate's commit"
  cat > "$ws/.workspace/repos.yml" <<'YML'
repos:
  - name: childrepo
    url: git@github.com:cornjacket/childrepo.git
    path: childrepo
    type: standard
    branch: main
    priority: 1
YML
}

test_status_subsystem() {
  section "8d. Status subsystem (author-scoped)"
  local ws; ws=$(new_ws ws-status)
  child_repo_with_commits "$ws"
  local S="$ws/.workspace/scripts"

  # sync is read-only and reports what it can see.
  local out
  out=$(python3 "$S/sync.py" 2>&1)
  case "$out" in *"ok       childrepo"*) ok "sync sees the local checkout" ;;
    *) bad "sync sees the local checkout" "$out" ;; esac

  out=$(python3 "$S/new-work.py" 2>&1)
  case "$out" in *"ACTIVE"*) ok "a repo with your commits is ACTIVE" ;;
    *) bad "a repo with your commits is ACTIVE" "$out" ;; esac
  case "$out" in *"land change 2"*) ok "commit telemetry is parsed" ;;
    *) bad "commit telemetry is parsed" "$out" ;; esac
  case "$out" in *"[Context]: exercise the telemetry parser."*)
      ok "the [Context]/[Impact] schema is extracted" ;;
    *) bad "the [Context]/[Impact] schema is extracted" "$out" ;; esac
  # THE author-scoping assertion: a teammate's commit and the file it touched
  # must both be absent from your rollup.
  case "$out" in *"teammate"*) bad "the teammate's commit is excluded" "leaked into the report" ;;
    *) ok "the teammate's commit is excluded" ;; esac
  case "$out" in *"g.txt"*) bad "the teammate's file is excluded from file stat" "g.txt leaked" ;;
    *) ok "the teammate's file is excluded from file stat" ;; esac

  # Full dry run: no LLM, deterministic output.
  python3 "$S/run.py" --dry-run >/dev/null 2>&1
  assert_file "run --dry-run writes summary.md"            "$ws/summary.md"
  assert_file "run --dry-run writes daily-plan-summary.md" "$ws/daily-plan-summary.md"
  assert_file "state.json is advanced"                     "$ws/.workspace/state/state.json"
  assert_grep "summary.md carries today's section"  '^## [0-9]{4}-[0-9]{2}-[0-9]{2}$' "$ws/summary.md"
  # No dated snapshot alongside it: the history is `git log -p` on the file
  # itself, which every run commits. A second on-disk copy grew without bound.
  assert_no_file "no dated archive is written" "$ws/.workspace/state/archive"

  # The window advanced, so a re-run finds nothing of yours...
  out=$(python3 "$S/new-work.py" 2>&1)
  case "$out" in *"INACTIVE"*) ok "the window advances (re-run reports INACTIVE)" ;;
    *) bad "the window advances (re-run reports INACTIVE)" "$out" ;; esac
  # ...and a teammate moving HEAD does NOT make it active for you.
  echo more >> "$ws/childrepo/g.txt"; git -C "$ws/childrepo" add -A
  git -C "$ws/childrepo" -c user.email=other@example.invalid -c user.name=Other \
    commit -qm "chore(other): teammate again"
  out=$(python3 "$S/new-work.py" 2>&1)
  case "$out" in *"INACTIVE"*) ok "a teammate's commit does not make it ACTIVE for you" ;;
    *) bad "a teammate's commit does not make it ACTIVE for you" "$out" ;; esac

  # An unresolved author would silently produce an empty rollup — refuse instead.
  subst_in_file "$ws/.workspace/config.yml" "$TEST_AUTHOR" "CHANGEME@example.invalid"
  assert_fails "a placeholder git_author hard-fails the run" python3 "$S/run.py" --dry-run
  subst_in_file "$ws/.workspace/config.yml" "CHANGEME@example.invalid" "$TEST_AUTHOR"

  # enabled: false drops the repo entirely.
  printf '    enabled: false\n' >> "$ws/.workspace/repos.yml"
  out=$(python3 "$S/new-work.py" 2>&1)
  case "$out" in *"no enabled repos"*) ok "enabled: false removes the repo" ;;
    *) bad "enabled: false removes the repo" "$out" ;; esac

  # Re-enable it: the block below appends new entries, and `enabled: false`
  # above was appended to whatever entry happened to be last.
  grep -v '^    enabled: false$' "$ws/.workspace/repos.yml" > "$ws/.yml.tmp"
  mv "$ws/.yml.tmp" "$ws/.workspace/repos.yml"

  # -------------------------------------------------------------------------
  # dogfood 16: a repo the run could not READ must appear in the deliverable.
  #
  # It used to be skipped with a warning on stderr — which on a scheduled remote
  # run goes to a job log nobody opens, so the committed rollup showed no trace
  # and a tracked repo silently vanished. "Absent" then read as "nothing to
  # report", which is a different and false claim.
  # -------------------------------------------------------------------------
  cat >> "$ws/.workspace/repos.yml" <<'YML'
  - name: phantom
    path: phantom
    type: standard
    branch: main
    url: https://example.invalid/phantom.git
YML

  python3 "$S/run.py" --dry-run >/dev/null 2>&1
  assert_grep "an unreadable repo is named in summary.md" 'phantom' "$ws/summary.md"
  assert_grep "...under its own heading"  'Not read this run'        "$ws/summary.md"
  assert_grep "...with an actionable cause" 'sources'                "$ws/summary.md"
  assert_grep "...and says the rollup does not cover it" \
    'does not cover them' "$ws/summary.md"

  # It must NOT be silenceable by report_inactivity — that flag is a claim about
  # the repo's activity, not about whether the run could read it.
  printf '    report_inactivity: false\n' >> "$ws/.workspace/repos.yml"
  python3 "$S/run.py" --dry-run >/dev/null 2>&1
  assert_grep "report_inactivity: false does not hide it" 'phantom' "$ws/summary.md"

  # A QUIET DAY is exactly when it would vanish: the whole body is inherited
  # from the last real section. The notice must describe THIS run, and must not
  # stack up across days.
  python3 "$S/run.py" --dry-run >/dev/null 2>&1
  assert_eq "the notice is not duplicated on a re-run" "1" \
    "$(grep -c 'Not read this run' "$ws/summary.md")"

  # And once the checkout exists, the notice goes away by itself.
  mkdir -p "$ws/phantom" && git -C "$ws/phantom" init -q
  git -C "$ws/phantom" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
    commit -q --allow-empty -m "feat(phantom): now readable"
  python3 "$S/run.py" --dry-run >/dev/null 2>&1
  assert_no_grep "a readable repo drops out of the notice" \
    'Not read this run' "$ws/summary.md"

}

test_aggregation() {
  section "8e. Plan aggregation (workspace first)"
  local ws; ws=$(new_ws ws-agg)
  child_repo_with_commits "$ws"
  mkdir -p "$ws/.workspace/daily-plans/childrepo"
  printf '# Daily plan — 2026-08-01\n\n## Focus / plan\n\n- Ship the backend\n' \
    > "$ws/.workspace/daily-plans/childrepo/daily-plan.md"

  python3 "$ws/.workspace/scripts/aggregate-plans.py" >/dev/null 2>&1
  local sum="$ws/daily-plan-summary.md"

  assert_grep "an At a glance table is rendered" '^\| Repo \| Pri \| Plan \| Focus \| Idle \|' "$sum"
  # 007's ordering contract: the workspace row leads the table and the body.
  assert_eq "the workspace row is FIRST in the table" "0" \
    "$(grep -n '^| ' "$sum" | grep -n 'workspace' | cut -d: -f1 | head -1 | awk '{print $1-3}')"
  assert_eq "the workspace section is FIRST in the body" "ws-agg (workspace)" \
    "$(grep -m1 '^## [^A]' "$sum" | sed 's/^## //; s/ — .*//')"
  assert_grep "the repo's focus bullet reaches the table" 'Ship the backend' "$sum"
  assert_grep "the repo URL is linkified from repos.yml" \
    '\[childrepo\]\(https://github.com/cornjacket/childrepo\)' "$sum"
  # An embedded plan's own headings must nest UNDER its section, not beside it.
  assert_grep "embedded plan headings are demoted" '^### Focus / plan$' "$sum"

  # A plan from last month is stale; a missing one says so rather than vanishing.
  printf '# Daily plan — 2020-01-01\n\n- old\n' > "$ws/.workspace/daily-plans/childrepo/daily-plan.md"
  python3 "$ws/.workspace/scripts/aggregate-plans.py" >/dev/null 2>&1
  assert_grep "a stale plan is flagged STALE" 'STALE' "$sum"
  rm -f "$ws/.workspace/daily-plans/childrepo/daily-plan.md"
  python3 "$ws/.workspace/scripts/aggregate-plans.py" >/dev/null 2>&1
  assert_grep "a missing plan is reported, not skipped" 'no plan' "$sum"

  # Deliverables are runtime: regeneration must not touch them. Scoped to those
  # paths on purpose — this fixture hand-writes repos.yml (bypassing the verbs),
  # so README.md's roster IS legitimately stale and update.sh refreshes it. That
  # catch-up is asserted below rather than being allowed to look like a leak.
  git -C "$ws" add -A; git -C "$ws" commit -qm "status output"
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_empty "update.sh leaves the deliverables alone" \
    "$(git -C "$ws" status --porcelain -- summary.md daily-plan-summary.md .workspace/state)"
  assert_grep "...but does refresh a roster stale from a hand-edited repos.yml" \
    '\*\*childrepo\*\*' "$ws/README.md"
}

# ---------------------------------------------------------------------------
# 8f. Repo verbs — add / delete / mute
# ---------------------------------------------------------------------------

# bare_origin <path> — a bare repo with one commit on main, usable as a remote.
bare_origin() {
  local bare=$1 seed="$1.seed"
  rm -rf "$bare" "$seed"
  git init -q --bare "$bare"
  git init -q "$seed"
  echo hello > "$seed/README.md"
  git -C "$seed" add -A
  git -C "$seed" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm init
  git -C "$seed" branch -M main
  git -C "$seed" remote add origin "$bare"
  git -C "$seed" push -q origin main
  rm -rf "$seed"
}

test_repo_verbs() {
  section "8f. Repo verbs (add / delete / mute)"
  local ws; ws=$(new_ws ws-verbs)
  local S="$ws/.workspace/scripts"
  local bare="$SANDBOX/origin-verbs.git"
  bare_origin "$bare"

  local header_before; header_before=$(grep -c '^#' "$ws/.workspace/repos.yml")

  # --- add ---
  python3 "$S/add-repo.py" "$bare" --name alpha --priority 1 --tags app,demo >/dev/null 2>&1
  assert_file "add-repo clones the checkout"     "$ws/alpha/.git"
  assert_grep "add-repo registers the entry"     '^  - name: alpha$' "$ws/.workspace/repos.yml"
  assert_grep "...with the flags it was given"   '^    priority: 1$'  "$ws/.workspace/repos.yml"
  assert_file "add-repo seeds a plan slot"       "$ws/.workspace/daily-plans/alpha/daily-plan.md"
  # repos.yml is CONTENT with a long explanatory header — a YAML round-trip
  # would silently delete every comment in it.
  assert_eq "the file's comments survive the edit" \
    "$header_before" "$(grep -c '^#' "$ws/.workspace/repos.yml")"
  # Re-running is a reconcile, not a refusal — but repointing an entry is not.
  # (8p covers the reconcile in full; this pins the refusal that guards it.)
  assert_fails "re-adding under a DIFFERENT url is refused" \
    python3 "$S/add-repo.py" "$SANDBOX/other.git" --name alpha

  # add-repo injects the commit kernel and deliberately leaves it UNCOMMITTED —
  # the workspace never commits inside a child repo. Land it the way a user
  # would, or every delete below would (correctly) refuse a dirty tree.
  git -C "$ws/alpha" add -A
  git -C "$ws/alpha" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
    commit -qm "docs(claude): commit-discipline kernel"
  git -C "$ws/alpha" push -q origin main

  # A failed clone must not leave a half-registered repo behind.
  python3 "$S/add-repo.py" "$SANDBOX/nonexistent.git" --name ghost >/dev/null 2>&1
  assert_no_grep "a failed clone registers nothing" 'name: ghost' "$ws/.workspace/repos.yml"

  # --- mute ---
  python3 "$S/mute-repo.py" alpha >/dev/null 2>&1
  assert_grep "mute-repo hides it on quiet days" '^    report_inactivity: false$' \
    "$ws/.workspace/repos.yml"
  python3 "$S/mute-repo.py" alpha --skip >/dev/null 2>&1
  assert_grep "--skip disables it entirely" '^    enabled: false$' "$ws/.workspace/repos.yml"
  python3 "$S/mute-repo.py" alpha --unmute >/dev/null 2>&1
  assert_grep "--unmute restores it" '^    enabled: true$' "$ws/.workspace/repos.yml"

  # --- delete: every refusal path ---
  echo scratch > "$ws/alpha/untracked.txt"
  assert_fails "delete-repo refuses a DIRTY checkout" python3 "$S/delete-repo.py" alpha
  rm -f "$ws/alpha/untracked.txt"

  echo more >> "$ws/alpha/README.md"
  git -C "$ws/alpha" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qam "local work"
  assert_fails "delete-repo refuses an UNPUSHED commit" python3 "$S/delete-repo.py" alpha
  git -C "$ws/alpha" push -q origin main

  git -C "$ws/alpha" checkout -q -b experiment
  echo x >> "$ws/alpha/README.md"
  git -C "$ws/alpha" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qam exp
  git -C "$ws/alpha" checkout -q main
  assert_fails "delete-repo refuses a branch with NO UPSTREAM" python3 "$S/delete-repo.py" alpha
  git -C "$ws/alpha" branch -q -D experiment

  echo tmp >> "$ws/alpha/README.md"
  git -C "$ws/alpha" stash -q
  assert_fails "delete-repo refuses a STASHED change" python3 "$S/delete-repo.py" alpha
  git -C "$ws/alpha" stash drop -q

  assert_file "...and the checkout survived every refusal" "$ws/alpha/.git"

  # --- delete: the clean path ---
  python3 "$S/delete-repo.py" alpha >/dev/null 2>&1
  assert_no_grep "delete-repo unregisters a clean repo" 'name: alpha' "$ws/.workspace/repos.yml"
  assert_no_file "...removes its checkout"              "$ws/alpha"
  assert_no_file "...and its plan slot"                 "$ws/.workspace/daily-plans/alpha"
  assert_grep "an emptied list is spelled 'repos: []'"  '^repos: \[\]$' "$ws/.workspace/repos.yml"

  # --keep-checkout unregisters without touching a dirty tree.
  python3 "$S/add-repo.py" "$bare" --name beta >/dev/null 2>&1
  echo scratch > "$ws/beta/untracked.txt"
  python3 "$S/delete-repo.py" beta --keep-checkout >/dev/null 2>&1
  assert_no_grep "--keep-checkout still unregisters" 'name: beta' "$ws/.workspace/repos.yml"
  assert_file "...and leaves the dirty checkout alone" "$ws/beta/untracked.txt"
}

# ---------------------------------------------------------------------------
# 8g. The remote status routine (daily.sh + the side-branch dance)
# ---------------------------------------------------------------------------
test_daily_routine() {
  section "8g. Remote status routine (daily.sh)"
  local bare="$SANDBOX/origin-daily.git"
  rm -rf "$bare"; git init -q --bare "$bare"
  local ws; ws=$(new_ws ws-daily --remote "$bare")
  git -C "$ws" push -q -u origin main

  assert_file "auto-merge workflow is emitted" "$ws/.github/workflows/auto-merge-status.yml"
  assert_file "claude workflow is emitted"     "$ws/.github/workflows/claude.yml"

  # A child repo with one of the developer's commits, so the run has work to do.
  mkdir -p "$ws/child"; git -C "$ws/child" init -q
  echo x > "$ws/child/f.txt"; git -C "$ws/child" add -A
  git -C "$ws/child" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "feat(x): work

- [Context]: give the routine something to summarize.
- [Impact]: adds f.txt."
  cat > "$ws/.workspace/repos.yml" <<'YML'
repos:
  - name: child
    url: git@github.com:cornjacket/child.git
    path: child
    type: standard
    branch: main
YML
  git -C "$ws" add -A; git -C "$ws" commit -qm "register child"; git -C "$ws" push -q origin main

  # Leave uncommitted edits lying around: a routine that swept these up would
  # commit the developer's half-finished work behind their back.
  echo "# my in-progress plan edit" >> "$ws/.workspace/daily-plans/_workspace/daily-plan.md"

  ( cd "$ws" && ./.workspace/scripts/daily.sh --dry-run ) >/dev/null 2>&1
  local branch; branch="auto/status-$(date -u +%Y-%m-%d)"

  assert_eq "the run pushes a dated side branch" "$branch" \
    "$(git -C "$ws" rev-parse --abbrev-ref HEAD)"
  case "$(git -C "$bare" for-each-ref --format='%(refname:short)' refs/heads/)" in
    *"$branch"*) ok "the side branch reached origin" ;;
    *) bad "the side branch reached origin" "not found on the remote" ;;
  esac

  # Only the routine's own files, and it must be a fast-forward or the
  # auto-merge workflow (--ff-only) would fail.
  local committed; committed=$(git -C "$ws" show --pretty=format: --name-only HEAD | grep -v '^$' | sort | tr '\n' ' ')
  assert_eq "it commits exactly the routine-owned files" \
    ".workspace/state/state.json daily-plan-summary.md summary.md " \
    "$committed"
  assert_grep "the developer's plan edit is still uncommitted" \
    '# my in-progress plan edit' "$ws/.workspace/daily-plans/_workspace/daily-plan.md"
  case "$(git -C "$ws" status --porcelain)" in
    *"daily-plans/_workspace/daily-plan.md"*) ok "...and shows as a working-tree change" ;;
    *) bad "...and shows as a working-tree change" "the routine swept it up" ;;
  esac

  if git -C "$ws" merge-base --is-ancestor origin/main HEAD; then
    ok "the side branch fast-forwards onto main"
  else
    bad "the side branch fast-forwards onto main" "auto-merge --ff-only would fail"
  fi

  # A second run the same day must reuse the branch, not die on "already exists".
  echo y >> "$ws/child/f.txt"; git -C "$ws/child" add -A
  git -C "$ws/child" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "feat(x): more

- [Context]: second run.
- [Impact]: more."
  if ( cd "$ws" && ./.workspace/scripts/daily.sh --dry-run ) >/dev/null 2>&1; then
    ok "a same-day re-run reuses the branch"
  else
    bad "a same-day re-run reuses the branch" "daily.sh failed on the second run"
  fi

  # Running the Python scripts drops bytecode inside the tracked control plane.
  assert_file "running the scripts creates __pycache__" "$ws/.workspace/scripts/__pycache__"
  case "$(git -C "$ws" status --porcelain)" in
    *__pycache__*) bad "bytecode is ignored, not tracked" "__pycache__ showed up in git status" ;;
    *) ok "bytecode is ignored, not tracked" ;;
  esac
  assert_eq "no bytecode was ever committed" "0" \
    "$(git -C "$ws" ls-files | grep -c pycache)"
}

# ---------------------------------------------------------------------------
# 8h. The morning pull trigger (pull.sh)
# ---------------------------------------------------------------------------
test_pull_trigger() {
  section "8h. Morning pull trigger (pull.sh)"
  local bare="$SANDBOX/origin-pull.git"
  rm -rf "$bare"; git init -q --bare "$bare"
  local ws; ws=$(new_ws ws-pull --remote "$bare")
  git -C "$ws" push -q -u origin main
  local P="$ws/.workspace/scripts/pull.sh"

  "$P" >/dev/null 2>&1
  assert_eq "up to date exits 0" "0" "$?"

  # Stand in for the overnight routine: land aggregates on origin/main.
  local clone="$SANDBOX/ws-pull-routine"
  rm -rf "$clone"; git clone -q "$bare" "$clone"
  printf '# summary\n\nthe rollup\n' > "$clone/summary.md"
  printf '# daily-plan-summary\n' > "$clone/daily-plan-summary.md"
  git -C "$clone" add -A
  git -C "$clone" -c user.email=r@r -c user.name=Routine commit -qm "status: rollup"
  git -C "$clone" push -q origin main

  local out; out=$("$P" 2>&1); local rc=$?
  assert_eq   "a fast-forward exits 0"          "0" "$rc"
  assert_file "...and summary.md arrived"       "$ws/summary.md"
  assert_file "...and daily-plan-summary.md too" "$ws/daily-plan-summary.md"
  case "$out" in *"updated summary.md"*) ok "it names what arrived" ;;
    *) bad "it names what arrived" "$out" ;; esac

  # Purely ahead: nothing to fast-forward to. Stop and name the fix.
  echo "note" >> "$ws/.workspace/daily-plans/_workspace/daily-plan.md"
  git -C "$ws" add -A; git -C "$ws" commit -qm "local: plan edit"
  local head_before; head_before=$(git -C "$ws" rev-parse HEAD)
  out=$("$P" 2>&1); rc=$?
  assert_eq "being ahead declines with exit 1" "1" "$rc"
  case "$out" in *"git push origin main"*) ok "...and names the fix" ;;
    *) bad "...and names the fix" "$out" ;; esac

  # Diverged: the case that must never be auto-resolved.
  echo more >> "$clone/summary.md"
  git -C "$clone" -c user.email=r@r -c user.name=Routine commit -qam "status: more"
  git -C "$clone" push -q origin main
  out=$("$P" 2>&1); rc=$?
  assert_eq "a diverged history declines with exit 1" "1" "$rc"
  case "$out" in *diverged*) ok "...and says diverged" ;;
    *) bad "...and says diverged" "$out" ;; esac
  assert_eq "...leaving local HEAD untouched" "$head_before" "$(git -C "$ws" rev-parse HEAD)"
  assert_eq "...and creating no merge commit" "1" \
    "$(git -C "$ws" rev-list --count "origin/main..HEAD")"

  # Misconfiguration is exit 2, distinct from a decline.
  local nr; nr=$(new_ws ws-pull-noremote)
  assert_eq "no origin exits 2" "2" \
    "$(:; "$nr/.workspace/scripts/pull.sh" >/dev/null 2>&1; echo $?)"
}

# ---------------------------------------------------------------------------
# 8i. Child commit-kernel injection
# ---------------------------------------------------------------------------
test_commit_kernel() {
  section "8i. Child commit-kernel injection"
  local ws; ws=$(new_ws ws-kernel)
  local S="$ws/.workspace/scripts"
  local bare="$SANDBOX/origin-kernel.git" seed="$SANDBOX/kernel-seed"
  rm -rf "$bare" "$seed"; git init -q --bare "$bare"
  git init -q "$seed"
  printf '# CLAUDE.md — my repo\n\nMy own house rules.\n' > "$seed/CLAUDE.md"
  git -C "$seed" add -A
  git -C "$seed" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm init
  git -C "$seed" branch -M main
  git -C "$seed" remote add origin "$bare"
  git -C "$seed" push -q origin main
  rm -rf "$seed"

  assert_file "the kernel template is emitted" "$ws/.workspace/templates/commit-kernel.md"

  python3 "$S/add-repo.py" "$bare" --name mine >/dev/null 2>&1
  local cm="$ws/mine/CLAUDE.md"
  assert_grep "add-repo injects the kernel"        'git-workspace-commits:begin' "$cm"
  assert_grep "the repo's own content is preserved" 'My own house rules\.'       "$cm"
  assert_grep "it carries the commit schema"        '\[Context\]'                "$cm"

  # It is commit-discipline ONLY: plans moved up into each developer's workspace.
  assert_no_grep "it does NOT ask for a daily-plan.md here" \
    'first line is exactly' "$cm"
  assert_grep "...and says plans live in the workspace" 'Daily plans do not live here' "$cm"

  # The block is committed to a SHARED repo, so it must name no workspace, no
  # developer, and no version — otherwise two developers tracking the same repo
  # overwrite each other's block on every injection.
  local block; block=$(sed -n '/git-workspace-commits:begin/,/git-workspace-commits:end/p' "$cm")
  case "$block" in
    *ws-kernel*) bad "the kernel names no workspace" "'ws-kernel' leaked into the block" ;;
    *) ok "the kernel names no workspace" ;;
  esac
  case "$block" in
    *"$TEST_AUTHOR"*) bad "the kernel names no developer" "the author leaked into the block" ;;
    *) ok "the kernel names no developer" ;;
  esac

  # The workspace must never commit inside a child repo.
  case "$(git -C "$ws/mine" status --porcelain)" in
    *CLAUDE.md*) ok "the change is left uncommitted in the child" ;;
    *) bad "the change is left uncommitted in the child" "it committed on your behalf" ;;
  esac
  assert_eq "...and the child has only its own commit" "1" \
    "$(git -C "$ws/mine" rev-list --count HEAD)"

  git -C "$ws/mine" add -A
  git -C "$ws/mine" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "docs: kernel"

  # Idempotent, and drift is detectable.
  local before; before=$(file_hash "$cm")
  python3 "$S/inject-kernel.py" --all >/dev/null 2>&1
  assert_eq "re-injection is byte-identical" "$before" "$(file_hash "$cm")"
  python3 "$S/inject-kernel.py" --check >/dev/null 2>&1
  assert_eq "--check passes when current" "0" "$?"

  subst_in_file "$cm" "Commit at **task granularity**" "AN OUTDATED RULE"
  assert_fails "--check catches a stale kernel" python3 "$S/inject-kernel.py" --check
  python3 "$S/inject-kernel.py" --all >/dev/null 2>&1
  assert_no_grep "...and --all refreshes it"   'AN OUTDATED RULE'          "$cm"
  assert_grep    "...restoring the real rule"  'Commit at \*\*task granularity\*\*' "$cm"
  assert_grep    "...while keeping the repo's own content" 'My own house rules\.' "$cm"
}

# ---------------------------------------------------------------------------
# 8i2. A repo can opt out of the commit kernel (task 33)
#
# Every repo in a workspace folder is registered, but a repo whose CLAUDE.md
# another tool generates, or a test fixture, must not get the block. The opt-out
# is `inject_kernel: false` in repos.yml, and ABSENT MEANS INJECT — the
# back-compat half is pinned here too, not only the new path.
# ---------------------------------------------------------------------------
test_kernel_opt_out() {
  section "8i2. Commit-kernel opt-out (inject_kernel: false)"
  local ws; ws=$(new_ws ws-optout)
  local S="$ws/.workspace/scripts" yml="$ws/.workspace/repos.yml" rm="$ws/README.md"
  local bare="$SANDBOX/origin-optout.git" out
  bare_origin "$bare"

  # --- absent field: exactly as before ---
  python3 "$S/add-repo.py" "$bare" --name plain >/dev/null 2>&1
  assert_no_grep "a default registration writes no inject_kernel field" \
    '^    inject_kernel:' "$yml"
  assert_grep "...and still injects the kernel" 'git-workspace-commits:begin' \
    "$ws/plain/CLAUDE.md"
  assert_no_grep "...and the roster shows no opt-out" 'no kernel' "$rm"

  # --- add-repo --no-kernel ---
  out=$(python3 "$S/add-repo.py" "$bare" --name gen --no-kernel 2>&1)
  assert_eq "--no-kernel records inject_kernel: false" "1" \
    "$(sed -n '/^  - name: gen$/,/^  - name:/p' "$yml" | grep -c '^    inject_kernel: false$')"
  assert_no_file "...and writes no CLAUDE.md into the child" "$ws/gen/CLAUDE.md"
  case "$out" in *"opted out"*) ok "...and says it opted out" ;;
                 *) bad "...and says it opted out" "$out" ;; esac
  assert_grep "the roster marks it 'no kernel'" '\| \*\*gen\*\* \|.*no kernel' "$rm"
  assert_no_grep "...and only it" '\| \*\*plain\*\* \|.*no kernel' "$rm"

  # Land plain's kernel so --check has a clean baseline.
  git -C "$ws/plain" add -A
  git -C "$ws/plain" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "docs: kernel"

  # --- inject-kernel honors it ---
  assert_succeeds "--check does not report an opted-out repo as missing" \
    python3 "$S/inject-kernel.py" --check
  python3 "$S/inject-kernel.py" --all >/dev/null 2>&1
  assert_no_file "--all skips an opted-out repo" "$ws/gen/CLAUDE.md"
  out=$(python3 "$S/inject-kernel.py" gen 2>&1)
  case "$out" in *"opted out"*) ok "naming it explicitly says it opted out" ;;
                 *) bad "naming it explicitly says it opted out" "$out" ;; esac
  assert_no_file "...and injects nothing" "$ws/gen/CLAUDE.md"

  # --- add-repo's reconcile honors it ---
  local before; before=$(file_hash "$yml")
  out=$(python3 "$S/add-repo.py" "$bare" --name gen 2>&1)
  assert_no_file "a reconcile does not inject into an opted-out repo" "$ws/gen/CLAUDE.md"
  assert_eq "...and leaves repos.yml byte-identical" "$before" "$(file_hash "$yml")"

  # --- refusals ---
  assert_fails "--opt-out needs repo names, not --all" \
    python3 "$S/inject-kernel.py" --all --opt-out
  assert_fails "--opt-out refuses an unregistered name" \
    python3 "$S/inject-kernel.py" ghost --opt-out
  assert_fails "--opt-out and --opt-in are exclusive" \
    python3 "$S/inject-kernel.py" gen --opt-out --opt-in

  # --- --opt-in clears it and injects ---
  python3 "$S/inject-kernel.py" gen --opt-in >/dev/null 2>&1
  assert_eq "--opt-in records inject_kernel: true" "1" \
    "$(sed -n '/^  - name: gen$/,/^  - name:/p' "$yml" | grep -c '^    inject_kernel: true$')"
  assert_grep "...and injects the kernel" 'git-workspace-commits:begin' "$ws/gen/CLAUDE.md"
  assert_no_grep "...and the roster drops the mark" 'no kernel' "$rm"

  # --- --opt-out on a registered repo; never removes a block ---
  python3 "$S/inject-kernel.py" plain --opt-out >/dev/null 2>&1
  assert_eq "--opt-out on a registered repo records false" "1" \
    "$(sed -n '/^  - name: plain$/,/^  - name:/p' "$yml" | grep -c '^    inject_kernel: false$')"
  assert_grep "...and does not remove the block already there" \
    'git-workspace-commits:begin' "$ws/plain/CLAUDE.md"
  subst_in_file "$ws/plain/CLAUDE.md" "Commit at **task granularity**" "AN OUTDATED RULE"
  python3 "$S/inject-kernel.py" --all >/dev/null 2>&1
  assert_grep "...and --all no longer refreshes it" 'AN OUTDATED RULE' "$ws/plain/CLAUDE.md"

  # --- reconcile back-fills --no-kernel only when the field is absent ---
  python3 "$S/add-repo.py" "$bare" --name third >/dev/null 2>&1
  rm -f "$ws/third/CLAUDE.md"   # undo the default injection; the field is absent
  python3 "$S/add-repo.py" "$bare" --name third --no-kernel >/dev/null 2>&1
  assert_eq "a reconcile with --no-kernel back-fills an absent field" "1" \
    "$(sed -n '/^  - name: third$/,/^  - name:/p' "$yml" | grep -c '^    inject_kernel: false$')"
  out=$(python3 "$S/add-repo.py" "$bare" --name gen --no-kernel 2>&1)
  assert_eq "...but never overwrites a recorded true" "1" \
    "$(sed -n '/^  - name: gen$/,/^  - name:/p' "$yml" | grep -c '^    inject_kernel: true$')"
  case "$out" in *"--opt-out"*) ok "...and points at --opt-out instead" ;;
                 *) bad "...and points at --opt-out instead" "$out" ;; esac

  # --- the make targets: plain `make` lists every verb, so these must exist ---
  out=$(make -C "$ws" 2>&1)
  case "$out" in *kernel-opt-out*) ok "make lists kernel-opt-out" ;;
                 *) bad "make lists kernel-opt-out" "$out" ;; esac
  case "$out" in *kernel-opt-in*) ok "make lists kernel-opt-in" ;;
                 *) bad "make lists kernel-opt-in" "$out" ;; esac
  rm -f "$ws/gen/CLAUDE.md"
  make -C "$ws" -s kernel-opt-out ARGS="gen" >/dev/null 2>&1
  assert_eq "make kernel-opt-out ARGS=<name> records false" "1" \
    "$(sed -n '/^  - name: gen$/,/^  - name:/p' "$yml" | grep -c '^    inject_kernel: false$')"
  assert_no_file "...and injects nothing" "$ws/gen/CLAUDE.md"
  make -C "$ws" -s kernel-opt-in ARGS="gen" >/dev/null 2>&1
  assert_eq "make kernel-opt-in ARGS=<name> records true" "1" \
    "$(sed -n '/^  - name: gen$/,/^  - name:/p' "$yml" | grep -c '^    inject_kernel: true$')"
  assert_grep "...and injects the kernel" 'git-workspace-commits:begin' "$ws/gen/CLAUDE.md"
  assert_fails "make kernel-opt-out with no ARGS is refused" make -C "$ws" -s kernel-opt-out
  assert_fails "make kernel-opt-in with no ARGS is refused"  make -C "$ws" -s kernel-opt-in
}

# ---------------------------------------------------------------------------
# 8j. The LIVE claude -p path, with `claude` stubbed
#
# --dry-run (covered in 8d) skips prompt rendering entirely, so the prompts
# themselves — the substitution, and what actually reaches the model — were
# never exercised. This puts a fake `claude` first on PATH that records each
# prompt it is handed and answers deterministically.
# ---------------------------------------------------------------------------
make_claude_stub() { # make_claude_stub <bindir>
  mkdir -p "$1"
  cat > "$1/claude" <<'STUB'
#!/usr/bin/env bash
# Stand-in for `claude -p`: records the prompt, answers deterministically.
prompt=$(cat)
if [ -n "${CLAUDE_STUB_LOG:-}" ]; then
  mkdir -p "$CLAUDE_STUB_LOG"
  n=$(find "$CLAUDE_STUB_LOG" -name 'prompt-*' | wc -l | tr -d ' ')
  printf '%s' "$prompt" > "$CLAUDE_STUB_LOG/prompt-$n.txt"
fi
[ "${CLAUDE_STUB_FAIL:-0}" = "1" ] && { echo "stub: simulated failure" >&2; exit 1; }
if printf '%s' "$prompt" | grep -q '^DRAFTS:'; then
  today=$(printf '%s' "$prompt" | sed -n 's/.*starting with `## \([0-9-]*\)`.*/\1/p' | head -1)
  printf '## %s\n\nSTUB-POLISHED\n' "${today:-unknown}"
else
  name=$(printf '%s' "$prompt" | sed -n 's/.*slice for repo `\([^`]*\)`.*/\1/p' | head -1)
  printf '### %s\n- STUB-SUMMARY for %s\n' "$name" "$name"
fi
STUB
  chmod 755 "$1/claude"
}

test_claude_pipeline() {
  section "8j. Live claude -p path (stubbed)"
  local bin="$SANDBOX/stub-bin"; rm -rf "$bin"; make_claude_stub "$bin"
  local log="$SANDBOX/stub-prompts"; rm -rf "$log"

  local ws; ws=$(new_ws ws-claude)
  local S="$ws/.workspace/scripts"

  # Two repos with the developer's commits (so the polish step triggers) and one
  # teammate commit that must never reach a prompt.
  local r
  for r in alpha beta; do
    mkdir -p "$ws/$r"; git -C "$ws/$r" init -q
    echo one > "$ws/$r/f.txt"; git -C "$ws/$r" add -A
    git -C "$ws/$r" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "feat($r): build the thing

- [Context]: exercise prompt rendering.
- [Impact]: adds f.txt to $r."
  done
  echo secret > "$ws/alpha/teammate.txt"; git -C "$ws/alpha" add -A
  git -C "$ws/alpha" -c user.email=other@example.invalid -c user.name=Other \
    commit -qm "chore(other): TEAMMATE-ONLY change"
  cat > "$ws/.workspace/repos.yml" <<'YML'
repos:
  - name: alpha
    url: git@github.com:cornjacket/alpha.git
    path: alpha
    type: standard
    branch: main
  - name: beta
    url: git@github.com:cornjacket/beta.git
    path: beta
    type: standard
    branch: main
YML

  ( cd "$ws" && PATH="$bin:$PATH" CLAUDE_STUB_LOG="$log" python3 "$S/run.py" ) >/dev/null 2>&1

  # Two ACTIVE repos -> two per-repo calls plus one polish call.
  assert_eq "claude is called once per repo, plus polish" "3" \
    "$(find "$log" -name 'prompt-*' 2>/dev/null | wc -l | tr -d ' ')"

  local prompts; prompts=$(cat "$log"/prompt-*.txt 2>/dev/null)
  case "$prompts" in
    *'{{'*) bad "every placeholder is substituted" "a {{...}} reached the model" ;;
    *) ok "every placeholder is substituted" ;;
  esac
  case "$prompts" in
    *"build the thing"*) ok "the prompt carries real commit telemetry" ;;
    *) bad "the prompt carries real commit telemetry" "telemetry missing" ;;
  esac
  case "$prompts" in
    *"exercise prompt rendering"*) ok "...including [Context]/[Impact]" ;;
    *) bad "...including [Context]/[Impact]" "schema lines missing" ;;
  esac
  # The author-scoping guarantee has to hold at the PROMPT boundary too: a
  # teammate's work must never be handed to the model as this developer's.
  case "$prompts" in
    *TEAMMATE-ONLY*) bad "no teammate work reaches the model" "it leaked into a prompt" ;;
    *) ok "no teammate work reaches the model" ;;
  esac
  case "$prompts" in
    *"ws-claude"*) ok "the polish prompt names the workspace" ;;
    *) bad "the polish prompt names the workspace" "{{WORKSPACE_NAME}} not filled" ;;
  esac

  assert_grep "the model's output lands in summary.md" 'STUB-POLISHED' "$ws/summary.md"

  # One ACTIVE repo must NOT trigger polish — there is nothing cross-repo to
  # merge, and paying for a second call would be waste.
  rm -rf "$log"
  local ws1; ws1=$(new_ws ws-claude-single)
  mkdir -p "$ws1/solo"; git -C "$ws1/solo" init -q
  echo one > "$ws1/solo/f.txt"; git -C "$ws1/solo" add -A
  git -C "$ws1/solo" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "feat(solo): work

- [Context]: single-repo day.
- [Impact]: adds f.txt."
  cat > "$ws1/.workspace/repos.yml" <<'YML'
repos:
  - name: solo
    url: git@github.com:cornjacket/solo.git
    path: solo
    type: standard
    branch: main
YML
  ( cd "$ws1" && PATH="$bin:$PATH" CLAUDE_STUB_LOG="$log" \
      python3 "$ws1/.workspace/scripts/run.py" ) >/dev/null 2>&1
  assert_eq "a single active repo skips the polish call" "1" \
    "$(find "$log" -name 'prompt-*' 2>/dev/null | wc -l | tr -d ' ')"
  assert_grep "...and its section still lands" 'STUB-SUMMARY for solo' "$ws1/summary.md"

  # --dry-run must not shell out at all.
  rm -rf "$log"
  echo two > "$ws1/solo/f.txt"; git -C "$ws1/solo" add -A
  git -C "$ws1/solo" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "feat(solo): more

- [Context]: second day.
- [Impact]: changes f.txt."
  ( cd "$ws1" && PATH="$bin:$PATH" CLAUDE_STUB_LOG="$log" \
      python3 "$ws1/.workspace/scripts/run.py" --dry-run ) >/dev/null 2>&1
  assert_eq "--dry-run calls claude zero times" "0" \
    "$(find "$log" 2>/dev/null -name 'prompt-*' | wc -l | tr -d ' ')"

  # WINDOWED, NOT A JOURNAL: the newer run REPLACES the older section rather
  # than stacking on top of it, so the file's size is bounded. The previous
  # run's model output must be gone, and exactly one section may remain.
  assert_eq "summary.md holds exactly one section" "1" \
    "$(grep -c '^## [0-9]' "$ws1/summary.md" | tr -d ' ')"
  assert_grep "...and it is the newest run"   'dry-run'      "$ws1/summary.md"
  assert_no_grep "...the older section is gone" 'STUB-SUMMARY' "$ws1/summary.md"

  # A failing model call must abort loudly, not write a half-built summary.
  # Needs fresh work, or the repo is INACTIVE and claude is never called at all.
  echo three > "$ws1/solo/f.txt"; git -C "$ws1/solo" add -A
  git -C "$ws1/solo" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "feat(solo): third

- [Context]: give the failing run something to summarize.
- [Impact]: changes f.txt."
  local before state_before
  before=$(file_hash "$ws1/summary.md")
  state_before=$(file_hash "$ws1/.workspace/state/state.json")
  ( cd "$ws1" && PATH="$bin:$PATH" CLAUDE_STUB_FAIL=1 \
      python3 "$ws1/.workspace/scripts/run.py" ) >/dev/null 2>&1
  assert_eq "a failing claude call aborts the run" "1" "$?"
  assert_eq "...leaving summary.md untouched" "$before" "$(file_hash "$ws1/summary.md")"
  # State must not advance past work that was never summarized, or the next run
  # would skip it and the day would silently vanish from the record.
  assert_eq "...and NOT advancing the commit window" \
    "$state_before" "$(file_hash "$ws1/.workspace/state/state.json")"

  # The same work is still pending, so a good run picks it up.
  rm -rf "$log"
  ( cd "$ws1" && PATH="$bin:$PATH" CLAUDE_STUB_LOG="$log" \
      python3 "$ws1/.workspace/scripts/run.py" ) >/dev/null 2>&1
  assert_eq "a retry after the failure summarizes the same work" "1" \
    "$(find "$log" -name 'prompt-*' 2>/dev/null | wc -l | tr -d ' ')"

  # A QUIET DAY CARRIES THE LAST REAL WORK FORWARD. Overwriting it with an
  # empty "No updates" list would read as "nothing has happened", when what is
  # true is "nothing has happened *since*". Back-date the section by hand so the
  # re-dating is visible (both runs here land on the same calendar day).
  rm -rf "$log"
  local dtoday; dtoday=$(date +%Y-%m-%d)
  subst_in_file "$ws1/summary.md" "## $dtoday" "## 2026-01-05"
  ( cd "$ws1" && PATH="$bin:$PATH" CLAUDE_STUB_LOG="$log" \
      python3 "$ws1/.workspace/scripts/run.py" ) >/dev/null 2>&1
  assert_grep "a quiet day re-dates the section, naming both dates" \
    "^## $dtoday — no new work since 2026-01-05$" "$ws1/summary.md"
  assert_grep "...keeping the last real activity verbatim" 'STUB-SUMMARY' "$ws1/summary.md"
  assert_eq "...with no model call" "0" \
    "$(find "$log" -name 'prompt-*' 2>/dev/null | wc -l | tr -d ' ')"
  assert_eq "...and still exactly one section" "1" \
    "$(grep -c '^## [0-9]' "$ws1/summary.md" | tr -d ' ')"

  # The activity date must not creep forward one quiet day at a time — it is
  # parsed back out of the heading, not re-derived from it.
  ( cd "$ws1" && PATH="$bin:$PATH" python3 "$ws1/.workspace/scripts/run.py" ) >/dev/null 2>&1
  assert_grep "a second quiet day keeps the ORIGINAL activity date" \
    "no new work since 2026-01-05" "$ws1/summary.md"

  # With NO prior section there is nothing to carry, so the inactivity report
  # is the whole story and must still be written.
  rm -f "$ws1/summary.md"
  ( cd "$ws1" && PATH="$bin:$PATH" python3 "$ws1/.workspace/scripts/run.py" ) >/dev/null 2>&1
  assert_grep "a first run with no activity still reports 'No updates'" \
    'No updates' "$ws1/summary.md"
}

# ---------------------------------------------------------------------------
# 8k. The kernel / guide / skill split
#
# The CLAUDE.md block is always-on context, so it must stay a small kernel: the
# rules that would be too late if they loaded on demand, plus a pointer. The
# procedure lives in .workspace/status-guide.md (agent-agnostic) and is surfaced
# on demand by the workspace-status skill. This test pins that split — a kernel
# that quietly re-absorbs the procedure is the failure mode.
# ---------------------------------------------------------------------------
test_guide_and_skill() {
  section "8k. On-demand guide and skill (kernel split)"
  local ws; ws=$(new_ws ws-guide)
  local guide="$ws/.workspace/status-guide.md"
  local skill="$ws/.claude/skills/workspace-status/SKILL.md"

  assert_file "the guide is emitted"            "$guide"
  assert_file "the skill is emitted"            "$skill"
  assert_no_grep "no placeholders survive in the guide" '\{\{' "$guide"
  assert_no_grep "no placeholders survive in the skill" '\{\{' "$skill"
  assert_grep "the guide is named for the workspace" '^# Workspace guide — ws-guide$' "$guide"
  assert_grep "the skill declares its name"     '^name: workspace-status$' "$skill"
  assert_grep "the skill points at the guide"   '\.workspace/status-guide\.md' "$skill"
  assert_empty "both are tracked by the allowlist" "$(git -C "$ws" status --porcelain)"

  # The guide is the canonical home for the routine seams (task 014's whole point).
  assert_grep "guide documents creating the /schedule routine" '/schedule' "$guide"
  assert_grep "guide documents the sources pre-clone list"     'sources'   "$guide"
  assert_grep "guide documents the ff-only pull"               'ff-only'   "$guide"
  assert_grep "guide documents the repo verbs"                 'delete-repo\.py' "$guide"
  assert_grep "guide separates project/status from summary.md" \
    'summary\.md.* is not .*\.workspace/project/status/' "$guide"

  # The kernel: small, and a pointer rather than a restatement.
  local block
  block=$(sed -n '/git-workspace:begin/,/git-workspace:end/p' "$ws/CLAUDE.md")
  local lines; lines=$(printf '%s\n' "$block" | wc -l | tr -d ' ')
  if [ "$lines" -le 60 ]; then ok "the managed block stays a kernel ($lines lines)"
  else bad "the managed block stays a kernel" "grew to $lines lines (limit 60)"; fi
  case "$block" in
    *".workspace/status-guide.md"*) ok "the kernel points at the guide" ;;
    *) bad "the kernel points at the guide" "no pointer in the managed block" ;;
  esac
  case "$block" in
    *"auto/status-"*|*launchd*|*StartCalendarInterval*)
      bad "the kernel does not restate routine mechanics" "found push/pull detail inline" ;;
    *) ok "the kernel does not restate routine mechanics" ;;
  esac

  # Machinery: overwritten, and OUR skill dir is mirrored — but the vendored
  # generator's sibling skill must survive, since we do not own it.
  echo 'VANDALIZED' >> "$guide"
  echo 'VANDALIZED' >> "$skill"
  echo 'stale' > "$ws/.claude/skills/workspace-status/RETIRED.md"
  git -C "$ws" add -A; git -C "$ws" commit -qm "vandalize the guide"
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_no_grep "a vandalized guide is restored" 'VANDALIZED' "$guide"
  assert_no_grep "a vandalized skill is restored" 'VANDALIZED' "$skill"
  assert_no_file "a stale file in our skill dir is pruned" \
    "$ws/.claude/skills/workspace-status/RETIRED.md"
  assert_file "the vendored task-system skill is NOT pruned" \
    "$ws/.claude/skills/task-system/SKILL.md"

  git -C "$ws" add -A; git -C "$ws" commit -qm restore
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_empty "and it settles back to zero diff" "$(git -C "$ws" status --porcelain)"

  # The skill is ours, not the vendored generator's, so --no-tasks keeps it.
  local nots; nots=$(new_ws ws-guide-notasks --no-tasks)
  assert_file "--no-tasks still emits our skill" \
    "$nots/.claude/skills/workspace-status/SKILL.md"
  assert_no_file "...and still no task-system skill" \
    "$nots/.claude/skills/task-system"
}

# ---------------------------------------------------------------------------
# 8l. Optional extras (task 016): the pre-commit hook and --create-remote
#
# Both are opt-in. The hook is exercised for real — install it, then try to
# commit a child repo and require the commit to FAIL. --create-remote is checked
# up to the point of the network call: the flag contract, the refusals, and the
# fact that a workspace is never stamped when the preconditions fail.
# ---------------------------------------------------------------------------
test_optional_extras() {
  section "8l. Optional extras (hook, --create-remote)"
  local ws; ws=$(new_ws ws-extras)
  local hook; hook="$(git -C "$ws" rev-parse --absolute-git-dir)/hooks/pre-commit"

  # Not installed unless asked for.
  assert_no_file "no hook without --with-hook" "$hook"
  assert_fails   "hook-check reports it missing" "$ws/.workspace/scripts/install-hooks.sh" --check

  "$ws/.workspace/scripts/install-hooks.sh" >/dev/null 2>&1
  assert_exec "install-hooks.sh installs an executable hook" "$hook"
  assert_grep "the hook execs guard.sh" 'guard\.sh' "$hook"
  local out
  out=$("$ws/.workspace/scripts/install-hooks.sh" 2>&1)
  case "$out" in *"already current"*) ok "re-running is idempotent" ;;
                 *) bad "re-running is idempotent" "$out" ;; esac
  "$ws/.workspace/scripts/install-hooks.sh" --check >/dev/null 2>&1
  assert_eq "--check passes once installed" "0" "$?"

  # The real thing: a staged child repo must abort the commit.
  mkdir -p "$ws/kid" && git -C "$ws/kid" init -q
  echo hi > "$ws/kid/f.txt"
  git -C "$ws/kid" add -A
  git -C "$ws/kid" -c user.email=t@t -c user.name=t commit -qm init
  git -C "$ws" add -f kid >/dev/null 2>&1
  assert_fails "the hook blocks a commit that swallows a child repo" \
    git -C "$ws" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -m "oops"
  git -C "$ws" reset -q; rm -rf "$ws/kid"

  # A foreign hook is never clobbered — that is unrecoverable work.
  printf '#!/bin/sh\necho mine\n' > "$hook"; chmod 755 "$hook"
  assert_fails "refuses to overwrite a hook it did not write" \
    "$ws/.workspace/scripts/install-hooks.sh"
  assert_grep "...leaving the foreign hook intact" 'echo mine' "$hook"
  assert_fails "refuses to remove a hook it did not write" \
    "$ws/.workspace/scripts/install-hooks.sh" --uninstall
  "$ws/.workspace/scripts/install-hooks.sh" --force >/dev/null 2>&1
  assert_grep "--force replaces it" 'guard\.sh' "$hook"
  "$ws/.workspace/scripts/install-hooks.sh" --uninstall >/dev/null 2>&1
  assert_no_file "--uninstall removes our own hook" "$hook"

  # setup.sh --with-hook wires it at stamp time.
  local wh; wh=$(new_ws ws-hooked --with-hook)
  assert_file "setup.sh --with-hook installs it" \
    "$(git -C "$wh" rev-parse --absolute-git-dir)/hooks/pre-commit"

  # --create-remote: contract and refusals. No network, no gh call.
  rm -rf "$SANDBOX/ws-cr"
  assert_fails "--create-remote conflicts with --remote" \
    "$GEN_ROOT/setup.sh" "$SANDBOX/ws-cr" --name ws-cr --author "$TEST_AUTHOR" \
      --create-remote --remote git@example.invalid:x/y.git
  assert_no_file "...and stamps nothing when it refuses" "$SANDBOX/ws-cr"
  assert_fails "--public without --create-remote is rejected" \
    "$GEN_ROOT/setup.sh" "$SANDBOX/ws-cr" --name ws-cr --author "$TEST_AUTHOR" --public
  assert_no_file "...and stamps nothing either" "$SANDBOX/ws-cr"

  # gh missing must fail BEFORE anything is written, not halfway through.
  local bin="$SANDBOX/nogh-bin"; rm -rf "$bin"; mkdir -p "$bin"
  assert_fails "no gh on PATH -> refuses up front" \
    env PATH="$bin:/usr/bin:/bin" "$GEN_ROOT/setup.sh" "$SANDBOX/ws-cr" \
      --name ws-cr --author "$TEST_AUTHOR" --create-remote
  assert_no_file "...leaving no half-stamped workspace" "$SANDBOX/ws-cr"

  local help="$SANDBOX/extras-help.txt"
  "$GEN_ROOT/setup.sh" --help > "$help" 2>&1
  assert_grep "--create-remote is documented in --help" '\-\-create-remote' "$help"
  assert_grep "--with-hook is documented in --help"     '\-\-with-hook'     "$help"
}

# ---------------------------------------------------------------------------
# 8o. Per-repo replan (dogfood 02)
#
# A plan is a REPORT of decisions already made, so this is deterministic: task
# state in, plan out, no model call. Which means the suite can assert the exact
# output — the whole argument for choosing this shape.
# ---------------------------------------------------------------------------
test_per_repo_replan() {
  section "8o. Per-repo replan (deterministic)"
  local ws; ws=$(new_ws ws-replan)
  local rp="$ws/.workspace/scripts/replan.sh"

  # A child repo carrying its own task-system, installed the same way a real one
  # would be: by the vendored generator.
  mkdir -p "$ws/kid" && git -C "$ws/kid" init -q
  "$GEN_ROOT/vendor/create-project-system/generate.sh" --target-repo "$ws/kid" \
      --tasks-dir project/tasks >/dev/null 2>&1
  git -C "$ws/kid" add -A
  git -C "$ws/kid" -c user.email=t@t -c user.name=t commit -qm init
  cat > "$ws/.workspace/repos.yml" <<'YML'
repos:
  - name: kid
    path: kid
    type: standard
    branch: main
    url: https://example.invalid/kid.git
  - name: ghost
    path: ghost
    type: standard
    branch: main
    url: https://example.invalid/ghost.git
  - name: off
    path: off
    type: standard
    branch: main
    url: https://example.invalid/off.git
    enabled: false
YML

  "$ws/kid/project/tasks/scripts/new-user-task.sh" --folder in-progress --name ship-the-thing \
    >/dev/null 2>&1
  "$ws/kid/project/tasks/scripts/new-user-task.sh" --folder backlog --name later-thing \
    >/dev/null 2>&1

  local out; out=$("$rp" 2>&1)
  local plan="$ws/.workspace/daily-plans/kid/daily-plan.md"
  assert_file "a repo with a task-system gets a plan" "$plan"
  assert_grep "its in-progress task lands under In progress" 'ship-the-thing' "$plan"
  assert_grep "its backlog task lands under Next up"         'later-thing'    "$plan"
  assert_grep "the plan says where it came from"  'Derived from `kid/project/tasks`' "$plan"
  assert_grep "the workspace's own plan is still drafted" 'Daily plan' \
    "$ws/.workspace/daily-plans/_workspace/daily-plan.md"

  # A registered repo with no checkout, and one switched off, are both skipped —
  # and skipped LOUDLY, so a missing plan is never a silent absence.
  case "$out" in *ghost*"not checked out"*) ok "a missing checkout is skipped, and says so" ;;
                 *) bad "a missing checkout is skipped, and says so" "$out" ;; esac
  assert_no_file "a repo with enabled:false gets no plan" \
    "$ws/.workspace/daily-plans/off/daily-plan.md"

  # Deterministic: the same task state renders byte-identically.
  local before; before=$(file_hash "$plan")
  out=$("$rp" 2>&1)
  assert_eq "re-running is byte-identical" "$before" "$(file_hash "$plan")"
  case "$out" in *"already current"*) ok "...and it says so rather than rewriting" ;;
                 *) bad "...and it says so rather than rewriting" "$out" ;; esac

  # The human's half survives a redraft, exactly like the workspace plan.
  printf '\n- a note I typed\n' >> "$plan"
  "$ws/kid/project/tasks/scripts/new-user-task.sh" --folder backlog --name third-thing >/dev/null 2>&1
  "$rp" >/dev/null 2>&1
  assert_grep "text under ## Notes survives"   'a note I typed' "$plan"
  assert_grep "...and the new task appeared"   'third-thing'    "$plan"

  # --repo targets one; --date sets the header; neither commits anything.
  "$rp" --repo kid --date 2026-12-25 >/dev/null 2>&1
  assert_eq "--repo + --date redraft just that plan" "# Daily plan — 2026-12-25" \
    "$(head -1 "$plan")"
  assert_no_grep "...leaving the workspace plan alone" '2026-12-25' \
    "$ws/.workspace/daily-plans/_workspace/daily-plan.md"
  assert_fails "an unknown --repo is rejected" "$rp" --repo nope
  case "$(git -C "$ws" diff --cached --name-only)" in
    "") ok "replan stages nothing" ;;
    *)  bad "replan stages nothing" "$(git -C "$ws" diff --cached --name-only)" ;;
  esac

  # No model call, ever: a stub `claude` that fails loudly must never be reached.
  local bin="$SANDBOX/replan-nocall"; rm -rf "$bin"; mkdir -p "$bin"
  printf '#!/bin/sh\necho "MODEL CALLED" >&2\nexit 9\n' > "$bin/claude"
  chmod 755 "$bin/claude"
  out=$( PATH="$bin:$PATH" "$rp" --date 2026-12-26 2>&1 )
  case "$out" in *"MODEL CALLED"*) bad "replan makes no model call" "$out" ;;
                 *) ok "replan makes no model call" ;; esac

  # A --repo target that is already current is still a target. This once
  # reported "no target named" for a real repo purely because nothing changed.
  "$rp" --repo kid --date 2026-12-26 >/dev/null 2>&1
  assert_succeeds "--repo on an already-current plan is not 'no such target'" \
    "$rp" --repo kid --date 2026-12-26

  # -------------------------------------------------------------------------
  # dogfood 22: an older generated task-system has no `inbox` folder. That is a
  # VERSION DIFFERENCE, not a failure — and it must not cost any repo its plan.
  #
  # The regression this pins is not "one plan was wrong": it is that a non-zero
  # exit from one folder listing killed the whole run, so every repo AFTER the
  # offending one was never drafted and never even named. Ordering matters here,
  # so `oldkid` is registered BEFORE `latekid`.
  # -------------------------------------------------------------------------
  mkdir -p "$ws/oldkid" && git -C "$ws/oldkid" init -q
  "$GEN_ROOT/vendor/create-project-system/generate.sh" --target-repo "$ws/oldkid" \
      --tasks-dir project/tasks >/dev/null 2>&1
  "$ws/oldkid/project/tasks/scripts/new-user-task.sh" --folder in-progress \
      --name legacy-layout-task >/dev/null 2>&1
  # Downgrade it to the older vocabulary.
  rm -rf "$ws"/oldkid/project/tasks/*/inbox
  git -C "$ws/oldkid" add -A
  git -C "$ws/oldkid" -c user.email=t@t -c user.name=t commit -qm init

  mkdir -p "$ws/latekid" && git -C "$ws/latekid" init -q
  "$GEN_ROOT/vendor/create-project-system/generate.sh" --target-repo "$ws/latekid" \
      --tasks-dir project/tasks >/dev/null 2>&1
  "$ws/latekid/project/tasks/scripts/new-user-task.sh" --folder in-progress \
      --name drafted-after-the-old-one >/dev/null 2>&1
  git -C "$ws/latekid" add -A
  git -C "$ws/latekid" -c user.email=t@t -c user.name=t commit -qm init

  cat >> "$ws/.workspace/repos.yml" <<'YML'
  - name: oldkid
    path: oldkid
    type: standard
    branch: main
    url: https://example.invalid/oldkid.git
  - name: latekid
    path: latekid
    type: standard
    branch: main
    url: https://example.invalid/latekid.git
YML

  out=$("$rp" --date 2026-12-27 2>&1) || true
  assert_grep "a task-system with no inbox still gets a plan" 'legacy-layout-task' \
    "$ws/.workspace/daily-plans/oldkid/daily-plan.md"
  assert_grep "...and its Triage section renders as empty, not broken" \
    '_Nothing in triage._' "$ws/.workspace/daily-plans/oldkid/daily-plan.md"

  # THE regression: the repo listed after it is still drafted.
  assert_file "a repo after it is still drafted" \
    "$ws/.workspace/daily-plans/latekid/daily-plan.md"
  assert_grep "...with its real task state" 'drafted-after-the-old-one' \
    "$ws/.workspace/daily-plans/latekid/daily-plan.md"
  case "$out" in *latekid*) ok "every repo is named in the output" ;;
                 *) bad "every repo is named in the output" "$out" ;; esac

  # A task-system whose lister does not answer at all is skipped LOUDLY —
  # never given a plausible-looking empty plan.
  mkdir -p "$ws/brokekid" && git -C "$ws/brokekid" init -q
  "$GEN_ROOT/vendor/create-project-system/generate.sh" --target-repo "$ws/brokekid" \
      --tasks-dir project/tasks >/dev/null 2>&1
  printf '#!/bin/sh\nexit 3\n' > "$ws/brokekid/project/tasks/scripts/list-tasks.sh"
  chmod 755 "$ws/brokekid/project/tasks/scripts/list-tasks.sh"
  git -C "$ws/brokekid" add -A
  git -C "$ws/brokekid" -c user.email=t@t -c user.name=t commit -qm init
  cat >> "$ws/.workspace/repos.yml" <<'YML'
  - name: brokekid
    path: brokekid
    type: standard
    branch: main
    url: https://example.invalid/brokekid.git
YML

  out=$("$rp" --date 2026-12-28 2>&1) || true
  case "$out" in *brokekid*"does not answer"*) ok "an unreadable lister is skipped, and says why" ;;
                 *) bad "an unreadable lister is skipped, and says why" "$out" ;; esac
  assert_no_file "...and gets no plausible-looking empty plan" \
    "$ws/.workspace/daily-plans/brokekid/daily-plan.md"
  assert_grep "...while the rest of the roster is still drafted" '2026-12-28' \
    "$ws/.workspace/daily-plans/latekid/daily-plan.md"
}

# ---------------------------------------------------------------------------
# 8n. The pending sweep (dogfood 01)
#
# The dangerous case: a repo you COMMITTED but never PUSHED looks perfectly
# clean to `git status`. Only a sweep at this level can see it. The detector is
# shared with delete-repo, so this also pins that the two never disagree.
# ---------------------------------------------------------------------------
test_pending_sweep() {
  section "8n. Pending work sweep (uncommitted + unpushed)"
  local ws; ws=$(new_ws ws-pending)
  local st="$ws/.workspace/scripts/status.py"

  # A child with a real upstream, so "ahead" is meaningful.
  local bare="$SANDBOX/pending-remote.git"; rm -rf "$bare"; git init -q --bare "$bare"
  git -C "$ws" -c init.defaultBranch=main clone -q "$bare" "$ws/kid" 2>/dev/null
  git -C "$ws/kid" -c user.email=t@t -c user.name=t commit -q --allow-empty -m seed
  git -C "$ws/kid" push -q -u origin HEAD:main 2>/dev/null
  cat > "$ws/.workspace/repos.yml" <<'YML'
repos:
  - name: kid
    path: kid
    type: standard
    branch: main
    url: https://example.invalid/kid.git
    routine_registered: true
YML
  git -C "$ws" add -A; git -C "$ws" commit -qm "register kid"

  local out
  out=$("$st" 2>&1)
  case "$out" in *kid*clean*) ok "a pushed child reads clean" ;;
                 *) bad "a pushed child reads clean" "$out" ;; esac
  assert_eq "...and the sweep exits 0" "0" "$("$st" >/dev/null 2>&1; echo $?)"

  # THE case: committed, not pushed. `git status` in that repo says nothing.
  git -C "$ws/kid" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "local work"
  assert_empty "git status in the child still reports nothing" \
    "$(git -C "$ws/kid" status --porcelain)"
  out=$("$st" 2>&1)
  case "$out" in *kid*unpushed*) ok "the sweep catches the unpushed commit" ;;
                 *) bad "the sweep catches the unpushed commit" "$out" ;; esac
  assert_eq "...and exits non-zero" "1" "$("$st" >/dev/null 2>&1; echo $?)"
  out=$("$st" -v 2>&1)
  case "$out" in *"1 commit(s) ahead"*) ok "-v names the finding" ;;
                 *) bad "-v names the finding" "$out" ;; esac

  # A repo with NO remote is local by design, not forgotten work.
  mkdir -p "$ws/solo" && git -C "$ws/solo" init -q
  git -C "$ws/solo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m only
  out=$("$st" --all 2>&1)
  case "$out" in *solo*"local-only"*) ok "a remoteless repo reads clean (local-only)" ;;
                 *) bad "a remoteless repo reads clean (local-only)" "$out" ;; esac

  # --all surfaces a checkout nobody registered; the default view does not.
  case "$out" in *solo*unregistered*) ok "--all flags an unregistered checkout" ;;
                 *) bad "--all flags an unregistered checkout" "$out" ;; esac
  out=$("$st" 2>&1)
  case "$out" in *solo*) bad "the default view omits unregistered repos" "$out" ;;
                 *) ok "the default view omits unregistered repos" ;; esac

  # The workspace's own uncommitted work is the easiest to forget.
  echo "scratch" >> "$ws/README.md"
  out=$("$st" 2>&1)
  case "$out" in *"(this workspace)"*dirty*) ok "the workspace's own dirt is reported" ;;
                 *) bad "the workspace's own dirt is reported" "$out" ;; esac
  git -C "$ws" checkout -q -- README.md

  # Shared detector: delete-repo must agree with what status just reported.
  local del
  del=$( (cd "$ws" && python3 .workspace/scripts/delete-repo.py kid) 2>&1 )
  case "$del" in *unpushed*) ok "delete-repo refuses on the same finding" ;;
                 *) bad "delete-repo refuses on the same finding" "$del" ;; esac
}

# ---------------------------------------------------------------------------
# 8p. Routine registration — the second, un-automatable phase (dogfood 10)
#
# `add-repo` can do everything except the one step that makes a repo readable to
# the remote run: adding it to the routine's `sources`, which lives in the Claude
# app. Skipping it fails SILENTLY — the run reports the repo as unreadable and
# omits it. So the outstanding state is a field in repos.yml, and the whole point
# of these assertions is that the two things that render it (the status gate and
# the summary banner) are projections which cannot disagree with that field.
# ---------------------------------------------------------------------------
test_routine_registration() {
  section "8p. Routine registration (phase two)"
  local ws; ws=$(new_ws ws-routine)
  local S="$ws/.workspace/scripts"
  local yml="$ws/.workspace/repos.yml"
  local sum="$ws/daily-plan-summary.md"
  local bare="$SANDBOX/origin-routine.git"
  bare_origin "$bare"

  # The workspace is a row in its own status output, so every membership edit
  # must be committed or `dirty` masks the exit code these assertions read.
  wcommit() { git -C "$ws" add -A; git -C "$ws" \
    -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "${1:-wip}" >/dev/null 2>&1; }
  rc_of() { "$S/status.py" >/dev/null 2>&1; echo $?; }

  # dogfood 21: the gate reports an outstanding registration only where a
  # routine EXISTS to be registered in. Everything below this line therefore
  # needs a routine_url; the no-routine half is asserted at the end.
  printf 'routine_url: https://claude.ai/code/routines/trig_TEST\n' >> "$ws/.workspace/config.yml"

  python3 "$S/add-repo.py" "$bare" --name gamma >/dev/null 2>&1
  assert_grep "a new entry is born OUTSTANDING" '^    routine_registered: false$' "$yml"
  # Land the kernel add-repo deliberately left uncommitted, so registration is
  # the only thing status can still be complaining about.
  git -C "$ws/gamma" add -A
  git -C "$ws/gamma" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
    commit -qm "docs(claude): commit-discipline kernel"
  git -C "$ws/gamma" push -q origin main
  wcommit "register gamma"

  local out
  out=$("$S/status.py" 2>&1)
  case "$out" in *gamma*"routine not registered"*) ok "status names the outstanding repo" ;;
                 *) bad "status names the outstanding repo" "$out" ;; esac
  assert_eq "...and the gate exits non-zero" "1" "$(rc_of)"
  out=$("$S/status.py" -v 2>&1)
  case "$out" in *"make routine-registered"*) ok "-v says how to clear it" ;;
                 *) bad "-v says how to clear it" "$out" ;; esac

  python3 "$S/aggregate-plans.py" >/dev/null 2>&1
  assert_grep "the summary opens with a banner"  'Routine registration incomplete' "$sum"
  assert_grep "...naming the repo"               '`gamma`' "$sum"
  # Above the table: the banner invalidates everything below it.
  assert_eq "...before the At a glance table" "before" \
    "$(awk '/Routine registration incomplete/{print "before"; exit} /At a glance/{print "after"; exit}' "$sum")"

  # A repo switched off is out of the run entirely, so it has no debt to report.
  python3 "$S/mute-repo.py" gamma --skip >/dev/null 2>&1; wcommit "mute gamma"
  assert_eq "a disabled repo is exempt from the gate" "0" "$(rc_of)"
  python3 "$S/aggregate-plans.py" >/dev/null 2>&1
  assert_no_grep "...and out of the banner"     'Routine registration incomplete' "$sum"
  python3 "$S/mute-repo.py" gamma --unmute >/dev/null 2>&1; wcommit "unmute gamma"
  assert_eq "...and re-enabling brings it back" "1" "$(rc_of)"

  # --- the clearing verb: the only writer of a true ---
  python3 "$S/routine-registered.py" gamma >/dev/null 2>&1; wcommit "gamma in sources"
  assert_grep "the verb clears the flag"        '^    routine_registered: true$' "$yml"
  assert_eq "...and the gate goes green"        "0" "$(rc_of)"
  python3 "$S/aggregate-plans.py" >/dev/null 2>&1
  assert_no_grep "...and the banner disappears" 'Routine registration incomplete' "$sum"
  assert_eq "--check agrees nothing is outstanding" "0" \
    "$(python3 "$S/routine-registered.py" --check >/dev/null 2>&1; echo $?)"

  python3 "$S/routine-registered.py" gamma --unset >/dev/null 2>&1; wcommit "unset"
  assert_grep "--unset puts it back to outstanding" '^    routine_registered: false$' "$yml"
  assert_fails "--check reports it" python3 "$S/routine-registered.py" --check

  # ABSENT MEANS OUTSTANDING — the case every repo registered before this field
  # existed is in. Failing open here would silently claim they were all done.
  grep -v 'routine_registered' "$yml" > "$yml.tmp" && mv "$yml.tmp" "$yml"
  wcommit "strip the flag"
  out=$("$S/status.py" 2>&1)
  case "$out" in *gamma*"routine not registered"*) ok "an ABSENT flag reads as outstanding" ;;
                 *) bad "an ABSENT flag reads as outstanding" "$out" ;; esac

  # --- add-repo reconciles instead of refusing ---
  out=$(python3 "$S/add-repo.py" "$bare" --name gamma 2>&1)
  assert_grep "re-running add-repo back-fills the missing flag" \
    '^    routine_registered: false$' "$yml"
  case "$out" in *reconciling*) ok "...and says it is reconciling" ;;
                 *) bad "...and says it is reconciling" "$out" ;; esac
  case "$out" in *"already current"*) ok "...leaving an up-to-date kernel alone" ;;
                 *) bad "...leaving an up-to-date kernel alone" "$out" ;; esac

  # A reconcile of a complete entry is a zero-line diff. This is what makes the
  # verb safe to re-run over a registered repo instead of unregistering first.
  local before; before=$(file_hash "$yml")
  out=$(python3 "$S/add-repo.py" "$bare" --name gamma 2>&1)
  assert_eq "a second reconcile changes nothing" "$before" "$(file_hash "$yml")"
  case "$out" in *"already complete"*) ok "...and says so" ;;
                 *) bad "...and says so" "$out" ;; esac

  # It repairs what IS missing: a deleted plan slot comes back.
  rm -rf "$ws/.workspace/daily-plans/gamma"
  python3 "$S/add-repo.py" "$bare" --name gamma >/dev/null 2>&1
  assert_file "a reconcile re-seeds a deleted plan slot" \
    "$ws/.workspace/daily-plans/gamma/daily-plan.md"

  # And it never overwrites a cleared flag with false — the one way a reconcile
  # could quietly undo work you actually did.
  python3 "$S/routine-registered.py" gamma >/dev/null 2>&1
  python3 "$S/add-repo.py" "$bare" --name gamma >/dev/null 2>&1
  assert_grep "a reconcile preserves a cleared flag" '^    routine_registered: true$' "$yml"

  # --all is the one-shot after populating `sources` in a single edit.
  python3 "$S/routine-registered.py" gamma --unset >/dev/null 2>&1
  python3 "$S/routine-registered.py" --all >/dev/null 2>&1
  assert_grep "--all clears every registered repo" '^    routine_registered: true$' "$yml"
  assert_fails "an unknown name is refused" python3 "$S/routine-registered.py" nosuchrepo

  # repos.yml is CONTENT: the header comments must survive every write above.
  assert_grep "the file's header survives the flag edits" '^# repos.yml' "$yml"

  # -------------------------------------------------------------------------
  # dogfood 21: a workspace with NO routine has no phase two, so nothing can be
  # outstanding. Before this, such a workspace was permanently red for a step
  # its owner had deliberately decided not to take — and the only way to green
  # it was to record a `true` that was not true.
  # -------------------------------------------------------------------------
  python3 "$S/routine-registered.py" --all --unset >/dev/null 2>&1
  grep -v '^routine_url:' "$ws/.workspace/config.yml" > "$ws/.cfg.tmp"
  mv "$ws/.cfg.tmp" "$ws/.workspace/config.yml"
  wcommit "drop the routine"

  out=$("$S/status.py" 2>&1)
  case "$out" in *"routine not registered"*) bad "no routine means no finding" "$out" ;;
                 *) ok "no routine means no finding" ;; esac
  assert_eq "...and the gate exits ZERO on a clean floor" "0" "$(rc_of)"

  # The banner is the other projection of the same fact — it must agree.
  python3 "$S/aggregate-plans.py" >/dev/null 2>&1
  assert_no_grep "...and the summary banner is silent too" \
    'Routine registration incomplete' "$sum"

  # Recording a registration that cannot be true is refused outright.
  assert_fails "routine-registered refuses with no routine" \
    python3 "$S/routine-registered.py" gamma
  assert_grep "...leaving the flag untouched" '^    routine_registered: false$' "$yml"
  assert_succeeds "--check says there is nothing to register" \
    python3 "$S/routine-registered.py" --check

  # Nothing is cached: restoring the routine brings the debt straight back.
  printf 'routine_url: https://claude.ai/code/routines/trig_TEST\n' >> "$ws/.workspace/config.yml"
  wcommit "restore the routine"
  out=$("$S/status.py" 2>&1)
  case "$out" in *gamma*"routine not registered"*) ok "restoring a routine restores the finding" ;;
                 *) bad "restoring a routine restores the finding" "$out" ;; esac
  assert_eq "...and the gate is red again" "1" "$(rc_of)"
}

# ---------------------------------------------------------------------------
# 8q. Routine sync — verifying `sources` instead of believing a flag (dogfood 20)
#
# The flag this replaces was not lying; it faithfully recorded that a human said
# they had done the edit, and `create-ai-builder` then sat out three rollups.
# So the assertions that matter here are the ones where the flag and the world
# DISAGREE — a check that only ever confirms what it was told is the flag again
# with extra steps.
#
# The API is reached with `claude -p`, which a test cannot call, so every case
# drives a saved payload through --from-file. That split is deliberate: the
# transport is three lines and the comparison is the part that can be wrong.
# ---------------------------------------------------------------------------
test_routine_sync() {
  section '8q. Routine sync (verify the routine sources list)'
  local ws; ws=$(new_ws ws-rsync)
  local S="$ws/.workspace/scripts"
  local fx="$SANDBOX/rsync-fixtures"; mkdir -p "$fx"
  local sync="python3 $S/routine-sync.py"

  # A roster that exercises the normalizer: repos.yml legitimately mixes SSH and
  # https-with-.git, while the routine stores bare https. Comparing raw strings
  # would report all three as drifted.
  cat > "$ws/.workspace/repos.yml" <<'YML'
repos:
  - name: alpha
    path: alpha
    type: standard
    branch: main
    url: git@github.com:acme/alpha.git
  - name: beta
    path: beta
    type: standard
    branch: main
    url: https://github.com/acme/beta.git
  - name: paused
    path: paused
    type: standard
    branch: main
    url: https://github.com/acme/paused.git
    enabled: false
YML
  printf 'routine_url: https://claude.ai/code/routines/trig_TEST\n' >> "$ws/.workspace/config.yml"

  # --- what SHOULD be pre-cloned -------------------------------------------
  local exp; exp=$(cd "$ws" && $sync --show-expected 2>&1)
  case "$exp" in *"https://github.com/acme/alpha"*) ok "an SSH remote normalizes to https" ;;
                 *) bad "an SSH remote normalizes to https" "$exp" ;; esac
  case "$exp" in *"https://github.com/acme/beta"*) ok "a .git suffix is stripped" ;;
                 *) bad "a .git suffix is stripped" "$exp" ;; esac
  case "$exp" in *acme/paused*) bad "an enabled:false repo is not expected" "$exp" ;;
                 *) ok "an enabled:false repo is not expected" ;; esac

  # --- fixtures -------------------------------------------------------------
  mkfix() { # mkfix <file> <url>...
    local out=$1; shift
    python3 - "$out" "$@" <<'PY'
import json, sys
out, urls = sys.argv[1], sys.argv[2:]
json.dump({"trigger": {"id": "trig_TEST", "job_config": {"ccr": {
    "environment_id": "env_x",
    "events": [{"data": {"message": {"content": "THE RUN PROMPT", "role": "user"}}}],
    "session_context": {"allowed_tools": ["Bash", "Read"], "model": "claude-sonnet-5",
                        "sources": [{"git_repository": {"url": u}} for u in urls]}}}}},
    open(out, "w"))
PY
  }
  local A=https://github.com/acme/alpha B=https://github.com/acme/beta
  mkfix "$fx/insync.json"  "$A" "$B"
  mkfix "$fx/missing.json" "$A"
  mkfix "$fx/extra.json"   "$A" "$B" https://github.com/acme/stranger

  # --- the three verdicts ---------------------------------------------------
  assert_succeeds "a matching routine verifies clean" \
    env -C "$ws" python3 "$S/routine-sync.py" --check --from-file "$fx/insync.json"

  local out rc
  out=$(cd "$ws" && $sync --check --from-file "$fx/missing.json" 2>&1); rc=$?
  assert_eq "a repo absent from \`sources\` exits 1" "1" "$rc"
  case "$out" in *MISSING*beta*) ok "...and names the repo that would vanish" ;;
                 *) bad "...and names the repo that would vanish" "$out" ;; esac

  out=$(cd "$ws" && $sync --check --from-file "$fx/extra.json" 2>&1); rc=$?
  assert_eq "an unregistered pre-clone exits 1" "1" "$rc"
  case "$out" in *EXTRA*stranger*) ok "...and names the stranger" ;;
                 *) bad "...and names the stranger" "$out" ;; esac

  # --- THE GUARD: unknown must never read as empty --------------------------
  # Both of these would report "every repo is missing" if the payload were
  # walked with .get() defaults, and "in sync" if an exception were swallowed.
  # Either way the operator learns something false, so the only right answer is
  # a third exit code that means "I could not tell".
  python3 - "$fx/nosources.json" <<'PY'
import json, sys
json.dump({"trigger": {"id": "t", "job_config": {"ccr": {"session_context": {
    "model": "claude-sonnet-5"}}}}}, open(sys.argv[1], "w"))
PY
  printf '{"trigger":{"id":"t","job_config":{}}}' > "$fx/shapechange.json"

  out=$(cd "$ws" && $sync --check --from-file "$fx/nosources.json" 2>&1); rc=$?
  assert_eq "a missing \`sources\` key exits 2, not 0 or 1" "2" "$rc"
  case "$out" in *"refusing to treat"*) ok "...and says it refused to guess" ;;
                 *) bad "...and says it refused to guess" "$out" ;; esac

  out=$(cd "$ws" && $sync --check --from-file "$fx/shapechange.json" 2>&1); rc=$?
  assert_eq "an unrecognized payload exits 2" "2" "$rc"

  # A workspace with no routine has no `sources` to drift from (dogfood 21).
  local ws2; ws2=$(new_ws ws-rsync-noroutine)
  assert_succeeds "no routine is a clean no-op, not an error" \
    env -C "$ws2" python3 "$ws2/.workspace/scripts/routine-sync.py" --check

  # --- the verdict outranks the flag, in BOTH directions --------------------
  # This is the mutation check for the whole seam: the flag is set to exactly
  # the wrong value each time, and the gate must follow the checked fact.
  #
  # The two repos need REAL checkouts, and the workspace needs to be committed.
  # status.py only attaches a routine finding to a repo that is actually cloned
  # (a missing checkout is already its own, louder finding), so asserting
  # against an uncloned fixture passes whether the gate works or not — the exit
  # code is 1 either way and the phrase never appears. Found by writing it wrong
  # first: three assertions here went green against a workspace where the
  # routine column could not have rendered at all.
  # `paused` gets a checkout too. `enabled: false` keeps it out of the rollup
  # and out of `sources`, but status still expects it on disk — an unchecked-out
  # repo reports `missing` and reddens the gate regardless of any routine state.
  local n
  for n in alpha beta paused; do
    bare_origin "$SANDBOX/origin-rsync-$n.git"
    git clone -q "$SANDBOX/origin-rsync-$n.git" "$ws/$n"
  done
  # Every repos.yml edit below is committed, because the workspace is a row in
  # its own output and an uncommitted lockfile reads as `dirty` — which would
  # turn the gate red for a reason that has nothing to do with the routine and
  # make every exit-code assertion here meaningless.
  wcommit() { git -C "$ws" add -A; git -C "$ws" \
    -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "${1:-wip}" >/dev/null 2>&1; }
  wcommit "roster"

  local st="python3 $S/status.py --no-verify"
  # The floor is clean, so the ONLY thing that can turn the gate red below is
  # the routine finding. Proven, not assumed.
  rm -f "$ws/.workspace/state/routine-check.json"
  python3 "$S/routine-registered.py" --all >/dev/null 2>&1; wcommit "flags true"
  assert_succeeds "baseline: a clean floor with every flag set is green" \
    env -C "$ws" python3 "$S/status.py" --no-verify
  writeverdict() { # writeverdict <in_sync> [missing-url]
    mkdir -p "$ws/.workspace/state"
    python3 - "$ws/.workspace/state/routine-check.json" "$@" <<'PY'
import json, sys
from datetime import datetime, timezone
out, in_sync = sys.argv[1], sys.argv[2] == "true"
missing = sys.argv[3:]
json.dump({"checked_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
           "in_sync": in_sync, "missing": missing, "extra": [], "trigger_id": "trig_TEST"},
          open(out, "w"))
PY
  }

  # Flag says registered; the routine says otherwise. The old gate went green
  # here — that is the production bug (`create-ai-builder`), reproduced.
  writeverdict false "$B"
  out=$(cd "$ws" && $st 2>&1); rc=$?
  case "$out" in *beta*"routine not registered"*)
      ok "a lying \`true\` flag is overruled by the checked state" ;;
    *) bad "a lying \`true\` flag is overruled by the checked state" "$out" ;; esac
  assert_eq "...and the gate goes red on an otherwise clean floor" "1" "$rc"
  # Line-scoped on purpose: `*alpha*routine not registered*` matches the whole
  # blob because alpha's row precedes beta's finding, so it would pass however
  # the gate behaved.
  case "$(printf '%s\n' "$out" | grep '^alpha ')" in
    *"routine not registered"*) bad "...and the in-sync repo stays clean" "$out" ;;
    *clean*) ok "...and the in-sync repo stays clean" ;;
    *) bad "...and the in-sync repo stays clean" "$out" ;; esac
  case "$out" in *"verified"*) ok "...and status says the answer was verified" ;;
                 *) bad "...and status says the answer was verified" "$out" ;; esac

  # The reverse: flag never set, but the repo genuinely IS pre-cloned.
  python3 "$S/routine-registered.py" --all --unset >/dev/null 2>&1; wcommit "flags false"
  writeverdict true
  out=$(cd "$ws" && $st 2>&1); rc=$?
  case "$out" in *"routine not registered"*)
      bad "a stale \`false\` flag is cleared by the checked state" "$out" ;;
    *) ok "a stale \`false\` flag is cleared by the checked state" ;; esac
  assert_eq "...and the gate goes green with every flag still false" "0" "$rc"

  # An aged-out verdict is not trusted; the gate falls back and SAYS it fell
  # back, rather than presenting a day-old answer as current.
  python3 - "$ws/.workspace/state/routine-check.json" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone
p = sys.argv[1]
v = json.load(open(p))
v["checked_at"] = (datetime.now(timezone.utc) - timedelta(hours=48)).isoformat(timespec="seconds")
json.dump(v, open(p, "w"))
PY
  out=$(cd "$ws" && $st 2>&1)
  case "$out" in *"NOT verified"*) ok "a stale verdict is announced, not silently reused" ;;
                 *) bad "a stale verdict is announced, not silently reused" "$out" ;; esac
  case "$out" in *beta*"routine not registered"*)
      ok "...and the flag takes over again" ;;
    *) bad "...and the flag takes over again" "$out" ;; esac

  # A corrupt verdict is the same as none — never a half-read answer.
  printf '{"checked_at": "not-a-date"' > "$ws/.workspace/state/routine-check.json"
  assert_succeeds "a truncated verdict file does not crash the gate" \
    env -C "$ws" python3 "$S/status.py" --no-verify --help

  # --no-verify and the sandbox env var both keep the gate off the network.
  out=$(cd "$ws" && WORKSPACE_NO_VERIFY=1 python3 "$S/status.py" 2>&1)
  case "$out" in *"could not verify"*) bad "WORKSPACE_NO_VERIFY makes no attempt" "$out" ;;
                 *) ok "WORKSPACE_NO_VERIFY makes no attempt" ;; esac

  # The Makefile's verb points at the verifier, not at the flag reporter.
  assert_grep "make routine-check calls routine-sync" \
    'routine-check:.*\n?' "$ws/Makefile"
  grep -A1 '^routine-check:' "$ws/Makefile" | grep -q 'routine-sync.py --check' \
    && ok "...specifically routine-sync.py --check" \
    || bad "...specifically routine-sync.py --check" "$(grep -A1 '^routine-check:' "$ws/Makefile")"
}

# ---------------------------------------------------------------------------
# 8m. The living README (task 019)
#
# README.md is the second hybrid: the generator owns the git-workspace-roster
# block, the user owns every other byte. The block must track membership without
# being remembered — so the verbs refresh it — and must stay byte-stable, or
# zero-diff dies.
# ---------------------------------------------------------------------------
test_living_readme() {
  section "8m. Living README (roster block)"
  local ws; ws=$(new_ws ws-readme)
  local rm="$ws/README.md"

  assert_grep "the roster block is emitted"    'git-workspace-roster:begin' "$rm"
  assert_grep "an empty workspace says so"     'No repos tracked yet'       "$rm"
  assert_grep "the deliverables are linked"    '\(daily-plan-summary\.md\)' "$rm"
  assert_no_grep "no archive is linked"        'state/archive/'             "$rm"
  assert_grep "...and git log is named as the history" 'git log -p'            "$rm"
  assert_grep "an unset routine is called out" 'Not set up yet'             "$rm"
  assert_no_grep "the seed placeholder is replaced" 'renders here on the first' "$rm"

  # A child repo whose README opens with a badge — the classic false positive.
  local seed="$SANDBOX/readme-seed"; rm -rf "$seed"; mkdir -p "$seed"
  git -C "$seed" init -q
  printf '# alpha\n\n[![build](img.svg)](ci)\n\nAlpha turns webhooks into pizza orders for a demo. Second sentence.\n' \
    > "$seed/README.md"
  git -C "$seed" add -A
  git -C "$seed" -c user.email=t@t -c user.name=t commit -qm init

  ( cd "$ws" && python3 .workspace/scripts/add-repo.py "$seed" --name alpha ) >/dev/null 2>&1
  assert_grep "add-repo scrapes a description into repos.yml" \
    'description: "Alpha turns webhooks' "$ws/.workspace/repos.yml"
  assert_no_grep "...and skips the badge line" 'description: "\[!\[' "$ws/.workspace/repos.yml"

  # GitHub's own description outranks the scrape — a human wrote it *as* a
  # one-liner. Stubbed on PATH so the suite never touches the network.
  local ghbin="$SANDBOX/gh-stub"; rm -rf "$ghbin"; mkdir -p "$ghbin"
  cat > "$ghbin/gh" <<'STUB'
#!/bin/sh
[ "$1" = "repo" ] && [ "$2" = "view" ] && { echo "The canonical GitHub blurb."; exit 0; }
exit 1
STUB
  chmod 755 "$ghbin/gh"
  ( cd "$ws" && PATH="$ghbin:$PATH" python3 .workspace/scripts/add-repo.py "$seed" --name ghrepo ) >/dev/null 2>&1
  assert_grep "the GitHub description wins over the README scrape" \
    'description: "The canonical GitHub blurb\."' "$ws/.workspace/repos.yml"

  # gh present but failing (not GitHub, not authed, no description) must fall
  # through to the scrape rather than leaving the repo undescribed.
  cat > "$ghbin/gh" <<'STUB'
#!/bin/sh
exit 1
STUB
  chmod 755 "$ghbin/gh"
  ( cd "$ws" && PATH="$ghbin:$PATH" python3 .workspace/scripts/add-repo.py "$seed" --name ghfail ) >/dev/null 2>&1
  assert_grep "a failing gh falls back to the README scrape" \
    'name: ghfail' "$ws/.workspace/repos.yml"
  assert_eq "...with the scraped text, not an empty description" "2" \
    "$(grep -c 'description: "Alpha turns webhooks' "$ws/.workspace/repos.yml" | tr -d ' ')"
  ( cd "$ws" && python3 .workspace/scripts/delete-repo.py ghrepo ) >/dev/null 2>&1
  ( cd "$ws" && python3 .workspace/scripts/delete-repo.py ghfail ) >/dev/null 2>&1
  assert_grep "the roster lists the repo"      '\*\*alpha\*\*'        "$rm"
  assert_grep "...with its description"        'Alpha turns webhooks' "$rm"
  assert_no_grep "...and no longer says empty" 'No repos tracked yet' "$rm"

  # An explicit description must survive YAML round-tripping unmangled.
  ( cd "$ws" && python3 .workspace/scripts/add-repo.py "$seed" --name beta \
      --description 'Beta: has a colon, a "quote", a #hash and a | pipe.' ) >/dev/null 2>&1
  assert_grep "--description round-trips through repos.yml" \
    'a #hash and a' "$ws/.workspace/repos.yml"
  assert_grep "...and a pipe is escaped so the table survives" \
    'a \\\| pipe' "$rm"

  # Registered but not checked out: the roster must say so, not omit it.
  ( cd "$ws" && python3 .workspace/scripts/add-repo.py "$seed" --name gamma --no-clone ) >/dev/null 2>&1
  assert_grep "an unmaterialized repo is flagged" 'not checked out' "$rm"
  assert_grep "...with the bootstrap nudge"       'make bootstrap'  "$rm"

  # The verbs keep it in sync without being asked.
  ( cd "$ws" && python3 .workspace/scripts/mute-repo.py beta ) >/dev/null 2>&1
  assert_grep "mute-repo refreshes the roster" 'muted' "$rm"
  ( cd "$ws" && python3 .workspace/scripts/mute-repo.py gamma --skip ) >/dev/null 2>&1
  assert_grep "--skip shows as skipped" 'skipped' "$rm"
  ( cd "$ws" && python3 .workspace/scripts/delete-repo.py gamma ) >/dev/null 2>&1
  assert_no_grep "delete-repo drops the row" 'gamma' "$rm"

  # routine_url turns the nudge into a link.
  printf 'routine_url: https://claude.ai/code/routines/trig_TEST\n' >> "$ws/.workspace/config.yml"
  ( cd "$ws" && python3 .workspace/scripts/render-readme.py ) >/dev/null 2>&1
  assert_grep "a configured routine is linked" 'trig_TEST' "$rm"
  assert_no_grep "...and the nudge is gone"    'Not set up yet' "$rm"

  # Byte-stability: the whole zero-diff invariant rides on this.
  local before after
  before=$(file_hash "$rm")
  ( cd "$ws" && python3 .workspace/scripts/render-readme.py ) >/dev/null 2>&1
  after=$(file_hash "$rm")
  assert_eq "re-rendering is byte-identical" "$before" "$after"
  ( cd "$ws" && python3 .workspace/scripts/render-readme.py --check ) >/dev/null 2>&1
  assert_eq "--check passes when current" "0" "$?"

  # The user's own text is content and must survive every render.
  printf '\n## My notes\n\nDo not lose this.\n' >> "$rm"
  ( cd "$ws" && python3 .workspace/scripts/add-repo.py "$seed" --name delta ) >/dev/null 2>&1
  assert_grep "text outside the markers survives a refresh" 'Do not lose this\.' "$rm"
  assert_grep "...and the new repo still landed"            '\*\*delta\*\*'      "$rm"

  git -C "$ws" add -A; git -C "$ws" commit -qm "roster"
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  assert_empty "update.sh over a rendered workspace: still zero diff" \
    "$(git -C "$ws" status --porcelain)"

  # A README with no markers (an older workspace, or the user's own) gains the
  # block by APPEND — update.sh is how an existing workspace catches up.
  local old; old=$(new_ws ws-readme-old)
  python3 - "$old/README.md" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()
i, j = t.find("<!-- git-workspace-roster:begin"), t.find("<!-- git-workspace-roster:end -->")
p.write_text(t[:i] + t[j + len("<!-- git-workspace-roster:end -->"):])
PY
  git -C "$old" add -A; git -C "$old" commit -qm "strip the block"
  "$GEN_ROOT/update.sh" "$old" >/dev/null 2>&1
  assert_grep "update.sh back-fills a missing block" 'git-workspace-roster:begin' "$old/README.md"
  git -C "$old" add -A; git -C "$old" commit -qm "back-filled"
  "$GEN_ROOT/update.sh" "$old" >/dev/null 2>&1
  assert_empty "...and settles at zero diff" "$(git -C "$old" status --porcelain)"

  # Malformed markers: refuse to guess, leave the file alone — but do NOT take
  # the machinery upgrade down with it. A dashboard is not a kernel.
  local bad; bad=$(new_ws ws-readme-bad)
  printf '# Mine\n\n<!-- git-workspace-roster:begin -->\nhalf open\n' > "$bad/README.md"
  before=$(file_hash "$bad/README.md")
  # No cd needed: the renderer resolves the workspace from its own location, not
  # from cwd — and `env -C` is not portable to the BSD env on macOS.
  assert_fails "a half-open block is refused" \
    python3 "$bad/.workspace/scripts/render-readme.py"
  assert_eq "...leaving the README untouched" "$before" "$(file_hash "$bad/README.md")"
  "$GEN_ROOT/update.sh" "$bad" >/dev/null 2>&1
  assert_eq "...and update.sh still succeeds (warns, does not abort)" "0" "$?"
  assert_eq "...still untouched afterwards" "$before" "$(file_hash "$bad/README.md")"
}

# ---------------------------------------------------------------------------
# 8r. The run directory and its status.json record (dispatch 001)
#
# A run directory holds one background child session's record. It is
# MACHINE-LOCAL: ignored by the wrapper, never touched by setup.sh or update.sh.
# The record must survive without `claude agents`, so the write/read test runs
# with `claude` absent from PATH.
# ---------------------------------------------------------------------------
test_run_directory() {
  section "8r. Run directory and status.json (dispatch 001)"
  local ws; ws=$(new_ws ws-runs)
  local rd="$ws/.workspace/runs/2026-11-28-childrepo-31"

  # 1. Ignored by the wrapper, and guard.sh still passes.
  assert_succeeds "git ignores .workspace/runs/x/status.json" \
    git -C "$ws" check-ignore -q .workspace/runs/x/status.json
  assert_fails "...but the rest of .workspace/ stays tracked" \
    git -C "$ws" check-ignore -q .workspace/repos.yml
  mkdir -p "$rd/turns"
  echo '{}' > "$rd/settings.json"
  echo 'work on task 31' > "$rd/turns/1.prompt.md"
  echo '{"result":"r"}' > "$rd/turns/1.json"
  : > "$rd/turns/1.stderr"
  git -C "$ws" add -A
  assert_empty "a run directory never reaches the wrapper index" \
    "$(git -C "$ws" status --porcelain)"
  local out rc
  out=$(cd / && "$ws/.workspace/scripts/guard.sh" 2>&1); rc=$?
  assert_eq "guard.sh passes with a run directory present" "0" "$rc"

  # 3. Write and read back an exited turn's record with no `claude` on PATH.
  #    The PATH holds python3 alone, so a hidden `claude` call would fail loud.
  local bin="$SANDBOX/runs-bin"; mkdir -p "$bin"
  # Link the real interpreter, not `command -v python3`: under pyenv (or asdf)
  # that is a shell shim, which needs its own tools on PATH.
  ln -sf "$(python3 -c 'import sys; print(sys.executable)')" "$bin/python3"
  if PATH="$bin" command -v claude >/dev/null 2>&1; then
    bad "claude is absent from the test PATH" "found: $(PATH="$bin" command -v claude)"
  else
    ok "claude is absent from the test PATH"
  fi
  out=$(PATH="$bin" python3 - "$ws/.workspace/scripts" "$rd" 2>&1 <<'PY'
import json, sys
sys.path.insert(0, sys.argv[1])
import _runs_lib as R
rd = sys.argv[2]
s = R.new_status(repo="childrepo", task="31", title="Add a reset email",
                 worktree="/abs/childrepo-31", branch="work/31",
                 session_id="0b4e7a52-1f6c-4d0e-9a51-7f0c2d9e3b11", pid=4242)
R.write_status(rd, s)
s = R.read_status(rd)
s.update(state=R.STOPPED, pid=None, exit_code=1, result_file=R.result_file(1))
R.write_status(rd, s)
print(json.dumps(R.read_status(rd), sort_keys=True))
PY
); rc=$?
  assert_eq "an exited turn's record writes and reads back without claude" "0" "$rc"
  local got want
  got=$(printf '%s' "$out" | python3 -c 'import json,sys; print(" ".join(sorted(json.load(sys.stdin))))' 2>&1)
  # The field list from the plan's 001 table, typed out here on purpose: the
  # test checks the code against the plan, not the code against itself.
  want="branch ended_at exit_code mode name pid repo result_file schema session_id started_at state task throttled_until title turn turn_pid updated_at worktree"
  assert_eq "read-back has every schema field and no other" "$want" "$got"
  got=$(printf '%s' "$out" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print(d["schema"], d["state"], d["turn"], d["pid"], d["exit_code"], d["result_file"], d["name"], d["turn_pid"])' 2>&1)
  assert_eq "read-back holds the exit record" \
    "6 stopped 1 None 1 turns/1.json child:childrepo:31 None" "$got"
  assert_empty "an atomic write leaves no temporary file" \
    "$(find "$rd" -maxdepth 1 -name '.status.*' 2>/dev/null)"

  # Schema 3 (005) added ended_at; schema 4 (013, decision 26) added mode;
  # schema 5 (decision 32) added turn_pid; schema 6 (decision 35) added
  # throttled_until. A v1 record reads as v6 with ended_at null and mode
  # branch; a v3 record reads as v6 with mode branch; v1-v4 records get
  # turn_pid null; every older record gets throttled_until null. The read
  # does not rewrite the file. A withdrawn v2 is refused.
  local v5_rd="$SANDBOX/runs-v5"; mkdir -p "$v5_rd"
  python3 - "$rd/status.json" "$v5_rd/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d.pop("throttled_until"); d["schema"] = 5
open(sys.argv[2], "w").write(json.dumps(d))
PY
  assert_eq "a schema-5 record reads as schema 6, with throttled_until null" "6 stopped None" \
    "$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; s = R.read_status(sys.argv[2]); print(s["schema"], s["state"], R.throttled_until_of(s))' \
       "$ws/.workspace/scripts" "$v5_rd" 2>&1)"
  python3 - "$v5_rd/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["throttled_until"] = None
open(sys.argv[1], "w").write(json.dumps(d))
PY
  assert_fails "read_status refuses a schema-5 record that already holds throttled_until" \
    python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; R.read_status(sys.argv[2])' \
    "$ws/.workspace/scripts" "$v5_rd"
  local v4_rd="$SANDBOX/runs-v4"; mkdir -p "$v4_rd"
  python3 - "$rd/status.json" "$v4_rd/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d.pop("turn_pid"); d.pop("throttled_until"); d["schema"] = 4
open(sys.argv[2], "w").write(json.dumps(d))
PY
  assert_eq "a schema-4 record reads as schema 6, with turn_pid null" "6 branch None" \
    "$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; s = R.read_status(sys.argv[2]); print(s["schema"], s["mode"], R.turn_pid_of(s))' \
       "$ws/.workspace/scripts" "$v4_rd" 2>&1)"
  python3 - "$v4_rd/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["turn_pid"] = None
open(sys.argv[1], "w").write(json.dumps(d))
PY
  assert_fails "read_status refuses a schema-4 record that already holds turn_pid" \
    python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; R.read_status(sys.argv[2])' \
    "$ws/.workspace/scripts" "$v4_rd"
  local v3_rd="$SANDBOX/runs-v3"; mkdir -p "$v3_rd"
  python3 - "$rd/status.json" "$v3_rd/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d.pop("mode"); d.pop("turn_pid"); d.pop("throttled_until"); d["schema"] = 3
open(sys.argv[2], "w").write(json.dumps(d))
PY
  assert_eq "a schema-3 record reads as schema 6, branch mode" "6 branch False" \
    "$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; s = R.read_status(sys.argv[2]); print(s["schema"], s["mode"], R.is_on_main(s))' \
       "$ws/.workspace/scripts" "$v3_rd" 2>&1)"
  local v1_rd="$SANDBOX/runs-v1"; mkdir -p "$v1_rd"
  python3 - "$rd/status.json" "$v1_rd/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d.pop("ended_at"); d.pop("mode"); d.pop("turn_pid"); d.pop("throttled_until"); d["schema"] = 1
open(sys.argv[2], "w").write(json.dumps(d))
PY
  local v1_hash; v1_hash=$(file_hash "$v1_rd/status.json")
  assert_eq "a schema-1 record reads as schema 6, branch mode, not ended" "6 branch None False" \
    "$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; s = R.read_status(sys.argv[2]); print(s["schema"], s["mode"], s["ended_at"], R.is_ended(s))' \
       "$ws/.workspace/scripts" "$v1_rd" 2>&1)"
  assert_eq "...and the read leaves the file as it was" "$v1_hash" "$(file_hash "$v1_rd/status.json")"
  sed -i.bak 's/"schema": 1/"schema": 2/' "$v1_rd/status.json"; rm -f "$v1_rd/status.json.bak"
  assert_fails "read_status refuses the withdrawn schema 2" \
    python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; R.read_status(sys.argv[2])' \
    "$ws/.workspace/scripts" "$v1_rd"

  # The reader refuses a record that does not match the schema.
  local bad_rd="$SANDBOX/runs-bad"; mkdir -p "$bad_rd"
  echo '{"schema":1,"state":"running"}' > "$bad_rd/status.json"
  assert_fails "read_status refuses a record with missing fields" \
    python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; R.read_status(sys.argv[2])' \
    "$ws/.workspace/scripts" "$bad_rd"
  assert_fails "write_status refuses an unknown state" \
    python3 -c '
import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
s = R.new_status(repo="r", task="1", title="t", worktree="/w", branch="b", session_id="u")
s["state"] = "done"; R.write_status(sys.argv[2], s)' \
    "$ws/.workspace/scripts" "$bad_rd"
  assert_fails "run_id refuses a task ID with a slash" \
    python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; R.run_id("r", "../x")' \
    "$ws/.workspace/scripts"
  assert_eq "run_id names the directory <date>-<repo>-<task>" "2026-11-28-childrepo-31" \
    "$(python3 -c 'import sys, datetime; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; print(R.run_id("childrepo", "31", datetime.date(2026, 11, 28)))' "$ws/.workspace/scripts" 2>&1)"

  # 2. update.sh leaves the run directory byte-for-byte alone, at zero diff.
  local before after f
  before=$(cd "$rd" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(file_hash "$f")"; done)
  "$GEN_ROOT/update.sh" "$ws" >/dev/null 2>&1
  after=$(cd "$rd" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(file_hash "$f")"; done)
  assert_eq "update.sh leaves every run-directory file unchanged" "$before" "$after"
  assert_eq "update.sh over a workspace with a run: wrapper diff is zero lines" \
    "0" "$(git -C "$ws" diff | wc -l | tr -d ' ')"
  assert_empty "...and nothing is modified or untracked" "$(git -C "$ws" status --porcelain)"

  # 4. The schema lives in one place: only _runs_lib.py names its fields, and
  #    the plan cites that file.
  local others
  others=$(grep -H -E '"(result_file|exit_code|session_id)"' \
      "$GEN_ROOT"/template/workspace/scripts/* 2>/dev/null \
    | grep -v '^[^:]*/_runs_lib\.py:' | cut -d: -f1 | sort -u)
  assert_empty "no other script restates the status.json fields" "$others"
  if grep -q '_runs_lib\.py' "$GEN_ROOT/docs/plans/dispatch/PLAN.md" "$GEN_ROOT/DESIGN.md" 2>/dev/null; then
    ok "the plan (or DESIGN.md) cites the schema's one home"
  else
    bad "the plan (or DESIGN.md) cites the schema's one home" "no mention of _runs_lib.py"
  fi
}

# ---------------------------------------------------------------------------
# 8s. The parent-instruction lister and the run's settings.json (dispatch 002
#     step 3, dogfood 32's lister)
#
# The lister walks from a child's parent up to / and lists every CLAUDE.md,
# CLAUDE.local.md, .claude/CLAUDE.md and .claude/rules/**/*.md, minus `keep`,
# never the user's global ~/.claude/ files. The fixture sits inside the real tree, so the real
# ancestors (this repo's CLAUDE.md and above) are listed too: the exact checks
# look only at paths under the fixture root, and a second check proves the
# lister also finds the real ancestors it was never told about.
# ---------------------------------------------------------------------------
test_parent_instructions() {
  section "8s. Parent-instruction lister and run settings.json (dispatch 002 step 3)"
  local ws; ws=$(new_ws ws-instr)
  local S="$ws/.workspace/scripts"
  local fx="$SANDBOX/instr-fx"
  rm -rf "$fx"
  local home="$fx/home" umb="$fx/home/src/umbrella"
  local w="$umb/ws" child="$umb/ws/child"
  mkdir -p "$home/.claude/rules" "$umb/.claude/rules/sub" "$w/.claude/rules" \
           "$child/.claude/rules" "$child/sub" "$w/other"
  echo g > "$home/.claude/CLAUDE.md"          # global: never listed
  echo g > "$home/.claude/rules/global.md"    # global: never listed
  echo h > "$home/CLAUDE.md"                  # a plain parent at ~: listed
  echo l > "$home/src/CLAUDE.local.md"
  echo u > "$umb/CLAUDE.md"                   # on the keep list below
  echo k > "$umb/.claude/CLAUDE.md"           # the .claude/ form: listed
  echo r > "$umb/.claude/rules/r.md"
  echo d > "$umb/.claude/rules/sub/deep.md"
  echo t > "$umb/.claude/rules/notes.txt"     # not .md: not listed
  echo w > "$w/CLAUDE.md"
  echo o > "$w/other/CLAUDE.md"               # a sibling, not a parent
  echo c > "$child/CLAUDE.md"                 # the child's own files
  echo c > "$child/CLAUDE.local.md"
  echo c > "$child/.claude/rules/own.md"
  echo c > "$child/.claude/CLAUDE.md"
  echo c > "$child/sub/CLAUDE.md"

  local fxr; fxr=$(cd "$fx" && pwd -P)
  # under_fx — the lister's output under the fixture, relative to it.
  under_fx() { grep "^$fxr/" | sed "s|^$fxr/||"; }
  local want="home/src/umbrella/ws/CLAUDE.md
home/src/umbrella/.claude/CLAUDE.md
home/src/umbrella/.claude/rules/r.md
home/src/umbrella/.claude/rules/sub/deep.md
home/src/CLAUDE.local.md
home/CLAUDE.md"

  local out rc
  out=$(HOME="$home" python3 "$S/parent-instructions.py" list "$child" --keep "$umb/CLAUDE.md" 2>&1); rc=$?
  assert_eq "the lister exits 0" "0" "$rc"
  assert_eq "lists each parent file nearest first, minus keep and the global files" \
    "$want" "$(printf '%s\n' "$out" | under_fx)"
  assert_no_grep "...never ~/.claude/CLAUDE.md or ~/.claude/rules/" '/home/\.claude/' <(printf '%s\n' "$out")
  assert_no_grep "...never the child's own files" '/ws/child/' <(printf '%s\n' "$out")
  local real_parent; real_parent=$(cd "$GEN_ROOT" && pwd -P)/CLAUDE.md
  assert_grep "...and the real ancestors above the fixture (no fixed root)" \
    "^$real_parent\$" <(printf '%s\n' "$out")

  out=$(HOME="$home" python3 "$S/parent-instructions.py" list "$child" 2>&1)
  assert_grep "without keep, the umbrella CLAUDE.md is listed" \
    "^$fxr/home/src/umbrella/CLAUDE.md\$" <(printf '%s\n' "$out")

  # ~ moves with $HOME, not with a fixed path: with HOME elsewhere, the
  # fixture's .claude/rules/ at home/ is an ordinary parent folder again.
  out=$(HOME="$SANDBOX/no-such-home" python3 "$S/parent-instructions.py" list "$child" 2>&1)
  assert_grep "with another HOME, home/.claude/rules/ is a plain parent" \
    "^$fxr/home/\.claude/rules/global\.md\$" <(printf '%s\n' "$out")
  assert_grep "...and home/.claude/CLAUDE.md is a plain parent's .claude/CLAUDE.md" \
    "^$fxr/home/\.claude/CLAUDE\.md\$" <(printf '%s\n' "$out")

  # Moving the tree moves the list: nothing above the start is assumed.
  local fx2="$SANDBOX/instr-fx-moved/deeper"
  rm -rf "$SANDBOX/instr-fx-moved"; mkdir -p "$fx2"; cp -R "$fx/home" "$fx2/"
  local fx2r; fx2r=$(cd "$fx2" && pwd -P)
  out=$(HOME="$fx2/home" python3 "$S/parent-instructions.py" list "$fx2/home/src/umbrella/ws/child" \
        --keep "$fx2/home/src/umbrella/CLAUDE.md" 2>&1)
  assert_eq "a moved tree gives the same list, relative to its new place" \
    "$want" "$(printf '%s\n' "$out" | grep "^$fx2r/" | sed "s|^$fx2r/||")"

  # A start through a symlink lists by the physical path (dogfood 32 fact 5).
  ln -sfn "$child" "$SANDBOX/instr-link"
  out=$(HOME="$home" python3 "$S/parent-instructions.py" list "$SANDBOX/instr-link" --keep "$umb/CLAUDE.md" 2>&1)
  assert_eq "a symlinked start lists the physical parents" "$want" "$(printf '%s\n' "$out" | under_fx)"

  assert_fails "a relative keep entry is refused" \
    python3 "$S/parent-instructions.py" list "$child" --keep CLAUDE.md
  assert_fails "a missing start directory is refused" \
    python3 "$S/parent-instructions.py" list "$fx/no-such-dir"
  local fixed
  fixed=$(grep -nE "['\"](/Users|/home/|/root|~/)" "$S/_instructions_lib.py" "$S/parent-instructions.py")
  assert_empty "the lister holds no hardcoded path" "$fixed"

  # The writer: <run>/settings.json from _runs_lib's run directory.
  local rid="2026-11-28-childrepo-31" rd="$ws/.workspace/runs/2026-11-28-childrepo-31"
  out=$(HOME="$home" python3 "$S/parent-instructions.py" run-settings --run "$rid" \
        --start "$child" --keep "$umb/CLAUDE.md" 2>&1); rc=$?
  assert_eq "run-settings exits 0" "0" "$rc"
  assert_eq "...and writes the run directory's settings.json" "$rd/settings.json" "$out"
  local listed
  listed=$(HOME="$home" python3 "$S/parent-instructions.py" list "$child" --keep "$umb/CLAUDE.md")
  local got
  got=$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(" ".join(sorted(d)))
print("\n".join(d["claudeMdExcludes"]))' "$rd/settings.json" 2>&1)
  assert_eq "settings.json holds claudeMdExcludes, equal to the list, and permissions (no hooks key; decisions 22, 31)" \
    "claudeMdExcludes permissions
$listed" "$got"
  assert_no_file "...and writes no status.json (that record is the launch's)" "$rd/status.json"
  assert_empty "...and leaves no temporary file" "$(find "$rd" -maxdepth 1 -name '.settings.*')"
  assert_empty "...and the run directory stays out of the wrapper index" \
    "$(git -C "$ws" status --porcelain)"
  assert_fails "run-settings refuses a bad run ID" \
    python3 "$S/parent-instructions.py" run-settings --run ../x --start "$child"
}

# ---------------------------------------------------------------------------
# 8t. Work start's short-lived worktree verb (dispatch 002 step 1, decisions 18, 20)
#
# add-worktree.py makes a worktree of a registered standard repo on a NEW
# branch and lists it in the MACHINE-LOCAL .workspace/runs/worktrees.json.
# remove-worktree.py removes it from the parent and drops the entry, refuses a
# dirty worktree, and keeps the branch. Neither changes a tracked wrapper file
# (decision 20). The entry stays out of everything that reads repos.yml
# (bootstrap, the rollup, the routine gate, sources, the README roster) and
# inside status and guard.sh.
# ---------------------------------------------------------------------------
test_worktree_verbs() {
  section "8t. Short-lived worktree verb (dispatch 002 step 1)"
  local ws; ws=$(new_ws ws-wt)
  local S="$ws/.workspace/scripts" Y="$ws/.workspace/repos.yml"
  local L="$ws/.workspace/runs/worktrees.json"
  local bare="$SANDBOX/origin-wt.git"
  bare_origin "$bare"
  python3 "$S/add-repo.py" "$bare" --name alpha >/dev/null 2>&1
  git -C "$ws/alpha" add -A
  git -C "$ws/alpha" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
    commit -qm "docs(claude): commit-discipline kernel"
  git -C "$ws/alpha" push -q origin main
  git -C "$ws" add -A
  git -C "$ws" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "workspace: add alpha"
  local yml_before readme_before
  yml_before=$(file_hash "$Y"); readme_before=$(file_hash "$ws/README.md")
  local sources_before
  sources_before=$(cd "$S" && python3 -c 'import _status_lib as L; print(L.expected_sources())')

  # --- create + list ---
  local out rc
  out=$(python3 "$S/add-worktree.py" alpha work/31 2>&1); rc=$?
  assert_eq "add-worktree exits 0" "0" "$rc"
  local wt="$ws/alpha-work-31"
  if [ -f "$wt/.git" ]; then ok "...makes a linked worktree (its .git is a file)"
  else bad "...makes a linked worktree (its .git is a file)" "$out"; fi
  assert_eq "...on the new branch" "work/31" "$(git -C "$wt" rev-parse --abbrev-ref HEAD)"
  assert_eq "...started from the parent's registered branch" \
    "$(git -C "$ws/alpha" rev-parse main)" "$(git -C "$wt" rev-parse HEAD)"
  local got
  got=$(cd "$S" && python3 -c '
import _runs_lib as R
w = next(w for w in R.read_worktrees() if w["name"] == "alpha-work-31")
print(w["path"], w["branch"], w["parent_repo_path"], w["run"])')
  assert_eq "...and lists it in the local list, with parent_repo_path (decision 20)" \
    "alpha-work-31 work/31 alpha None" "$got"
  assert_eq "...not in repos.yml" "$yml_before" "$(file_hash "$Y")"
  assert_eq "...not in the README roster" "$readme_before" "$(file_hash "$ws/README.md")"
  assert_empty "...so the wrapper's git status stays clean" "$(git -C "$ws" status --porcelain)"
  if git -C "$ws" check-ignore -q .workspace/runs/worktrees.json; then
    ok "...the list is under the ignored .workspace/runs/"
  else bad "...the list is under the ignored .workspace/runs/" "not ignored"; fi
  assert_no_file "...and seeds no plan slot (the daily run skips it)" \
    "$ws/.workspace/daily-plans/alpha-work-31"

  # --- refusals on create ---
  local before; before=$(file_hash "$L")
  assert_fails "add-worktree refuses an existing branch (one branch per run)" \
    python3 "$S/add-worktree.py" alpha work/31 --name other
  assert_fails "add-worktree refuses an unregistered repo" \
    python3 "$S/add-worktree.py" nosuch work/1
  assert_fails "add-worktree refuses a listed worktree as the parent" \
    python3 "$S/add-worktree.py" alpha-work-31 work/2
  assert_fails "add-worktree refuses a name already in the local list" \
    python3 "$S/add-worktree.py" alpha work/5 --name alpha-work-31
  assert_fails "add-worktree refuses a name already in repos.yml" \
    python3 "$S/add-worktree.py" alpha work/6 --name alpha
  assert_fails "add-worktree refuses a bad base, and" \
    python3 "$S/add-worktree.py" alpha work/3 --base no-such-ref
  assert_eq "...no refusal touched the local list" "$before" "$(file_hash "$L")"
  assert_eq "...or repos.yml" "$yml_before" "$(file_hash "$Y")"
  assert_no_file "...or left a worktree behind" "$ws/alpha-work-3"

  # --- make lists both verbs ---
  out=$(make -C "$ws" 2>&1)
  assert_grep "make (no target) lists add-worktree" 'add-worktree' <(printf '%s\n' "$out")
  assert_grep "make (no target) lists remove-worktree" 'remove-worktree' <(printf '%s\n' "$out")

  # --- nothing that reads repos.yml sees it ---
  # A routine makes the gate live: alpha's flag is false, so alpha is pending,
  # and the worktree must not be pending beside it.
  printf 'routine_url: https://claude.ai/code/routines/trig_TEST\n' >> "$ws/.workspace/config.yml"
  got=$(cd "$S" && python3 -c '
import _status_lib as L
print(" ".join(r["name"] for r in L.load_repos()))
print(" ".join(r["name"] for r in L.routine_pending()))
print(L.expected_sources())
print(" ".join(e["name"] for e in L.gather_report(today="2026-11-28")))')
  assert_eq "repos.yml readers, the rollup, routine gate and sources list skip the worktree" \
    "alpha
alpha
$sources_before
alpha" "$got"
  python3 "$S/render-readme.py" >/dev/null 2>&1
  assert_no_grep "...and so does a fresh README roster" 'alpha-work-31' "$ws/README.md"
  git -C "$ws" checkout -q -- .workspace/config.yml README.md
  out=$(cd / && "$S/status.py" --no-verify 2>&1)
  assert_grep "status still shows the worktree row, from the local list" \
    '^alpha-work-31 +worktree +work/31 ' <(printf '%s\n' "$out")
  out=$(cd / && "$S/status.py" --no-verify --all 2>&1)
  assert_no_grep "...and --all does not call it unregistered" 'alpha-work-31 +unregistered' \
    <(printf '%s\n' "$out")

  # --- guard.sh protects it like any child ---
  # git will not stage a file inside a nested checkout, so the slip that can
  # happen is staging the worktree itself, as a gitlink.
  git -C "$ws" add -f alpha-work-31 2>/dev/null
  out=$(cd / && "$S/guard.sh" 2>&1); rc=$?
  assert_eq "guard.sh refuses the worktree staged into the wrapper" "1" "$rc"
  assert_grep "...and names its listed path" "managed repo 'alpha-work-31'" \
    <(printf '%s\n' "$out")
  git -C "$ws" rm -rq --cached alpha-work-31
  out=$(cd / && "$S/guard.sh" 2>&1); rc=$?
  assert_eq "guard.sh passes once it is unstaged" "0" "$rc"
  cp "$L" "$SANDBOX/worktrees.json.bak"; echo '{not json' > "$L"
  out=$(cd / && "$S/guard.sh" 2>&1); rc=$?
  assert_eq "guard.sh fails on an unreadable local list, rather than skip it" "1" "$rc"
  out=$(cd / && "$S/status.py" --no-verify 2>&1); rc=$?
  assert_eq "...and so does status" "1" "$rc"
  cp "$SANDBOX/worktrees.json.bak" "$L"
  echo hi > "$wt/new.txt"

  # --- remove refuses a dirty worktree ---
  before=$(file_hash "$L")
  assert_fails "remove-worktree refuses a dirty worktree" \
    python3 "$S/remove-worktree.py" alpha-work-31
  assert_file "...the worktree survives" "$wt/new.txt"
  assert_eq "...and the local list is unchanged" "$before" "$(file_hash "$L")"
  rm -f "$wt/new.txt"

  # --- bootstrap ignores the local list ---
  out=$("$S/bootstrap.sh" 2>&1); rc=$?
  assert_eq "bootstrap exits 0 with a work-start worktree present" "0" "$rc"
  assert_no_grep "...and never names it" 'alpha-work-31' <(printf '%s\n' "$out")

  # --- bootstrap still reports a repos.yml worktree whose branch is missing ---
  # A long-lived `type: worktree` entry (dogfood 12) stays in repos.yml. On a
  # machine without its branch, bootstrap says so and finishes the replay.
  python3 - "$S" <<'PY'
import sys; sys.path.insert(0, sys.argv[1])
import _repos_edit as R, _status_lib as L
t = L.REPOS_YML.read_text()
L.REPOS_YML.write_text(R.append_entry(t, R.render_entry([
    ("name", "alpha-lts"), ("path", "alpha-lts"), ("type", "worktree"),
    ("branch", "lts/9"), ("parent_repo_path", "alpha")])))
PY
  out=$("$S/bootstrap.sh" 2>&1); rc=$?
  assert_eq "bootstrap does not stop on a worktree branch that is not there" "0" "$rc"
  assert_grep "...it prints an ERROR for that entry" 'ERROR +alpha-lts .*not found' \
    <(printf '%s\n' "$out")
  assert_grep "...and finishes the replay" 'Bootstrap complete' <(printf '%s\n' "$out")
  assert_fails "remove-worktree refuses a repos.yml worktree entry (use delete-repo)" \
    python3 "$S/remove-worktree.py" alpha-lts
  git -C "$ws" checkout -q -- .workspace/repos.yml

  # --- remove ---
  echo c > "$wt/c.txt"
  git -C "$wt" add c.txt
  git -C "$wt" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "feat: run work"
  local tip; tip=$(git -C "$wt" rev-parse HEAD)
  python3 "$S/add-worktree.py" alpha work/32 >/dev/null 2>&1
  git -C "$ws/alpha" worktree remove "$ws/alpha-work-32"
  out=$(python3 "$S/remove-worktree.py" alpha-work-32 2>&1); rc=$?
  assert_eq "remove-worktree drops an entry whose folder is gone" "0" "$rc"
  assert_no_grep "...from the local list" '"alpha-work-32"' "$L"
  assert_fails "remove-worktree refuses a standard entry" \
    python3 "$S/remove-worktree.py" alpha
  assert_fails "remove-worktree refuses a name it does not list" \
    python3 "$S/remove-worktree.py" nosuch
  out=$(python3 "$S/remove-worktree.py" alpha-work-31 2>&1); rc=$?
  assert_eq "remove-worktree removes a clean worktree" "0" "$rc"
  assert_no_file "...its folder" "$wt"
  assert_no_grep "...its entry" 'alpha-work-31' "$L"
  assert_no_grep "...and git's record of it" 'alpha-work-31' \
    <(git -C "$ws/alpha" worktree list)
  assert_eq "...and keeps the branch, with its commit" "$tip" \
    "$(git -C "$ws/alpha" rev-parse --verify --quiet work/31)"
  assert_eq "...leaving repos.yml as it was" "$yml_before" "$(file_hash "$Y")"
  assert_empty "...and the wrapper's git status clean" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 8u. The launch and the turn script (dispatch 002 steps 2, 4, 5)
#
# start-work.py makes the worktree (listed machine-locally, decision 20), the run directory, settings.json and the
# session ID, starts turn 1 detached through run-turn.py, and returns at once.
# run-turn.py records each turn's start and exit in status.json. `claude` is a
# STUB on PATH: no network, no tokens. The stub logs its argv, cwd and stdin,
# waits while a gate file is absent, and prints a JSON result (or none).
# ---------------------------------------------------------------------------

# run_field <run-dir> <field> — one status.json field, as Python prints it.
run_field() {
  python3 -c 'import json, sys; print(json.load(open(sys.argv[1] + "/status.json"))[sys.argv[2]])' "$1" "$2" 2>/dev/null
}

# wait_for <seconds> <command...> — poll every 0.1 s until the command succeeds.
wait_for() {
  local limit=$1; shift
  local i=0
  while [ "$i" -lt $((limit * 10)) ]; do
    "$@" >/dev/null 2>&1 && return 0
    sleep 0.1; i=$((i + 1))
  done
  return 1
}
run_has_pid()     { [ "$(run_field "$1" pid)" != "None" ] && [ -n "$(run_field "$1" pid)" ]; }
run_not_running() { local s; s=$(run_field "$1" state); [ -n "$s" ] && [ "$s" != "running" ]; }
run_exited()      { [ "$(run_field "$1" exit_code)" != "None" ] && [ -n "$(run_field "$1" exit_code)" ]; }

write_claude_stub() { # write_claude_stub <dir>
  mkdir -p "$1"
  cat > "$1/claude" <<'PY'
#!/usr/bin/env python3
# Stub claude for the work-start tests: no network, no tokens.
import json, os, sys, time
args = sys.argv[1:]
log = os.environ.get("STUB_LOG")
if log:
    with open(log, "a") as f:
        f.write(json.dumps({"argv": args, "cwd": os.getcwd(),
                            "stdin_tty": sys.stdin.isatty(), "stdin": sys.stdin.read()}) + "\n")
gate = os.environ.get("STUB_GATE")
while gate and not os.path.exists(gate):
    time.sleep(0.05)
sid = None
for flag in ("--session-id", "-r"):
    if flag in args:
        sid = args[args.index(flag) + 1]
out = os.environ.get("STUB_OUT", "json")
if out == "json":
    print(json.dumps({"type": "result", "is_error": False, "session_id": sid,
                      "result": "stub reply"}))
elif out == "garbage":
    print("not json")
print("stub stderr line", file=sys.stderr)
sys.exit(int(os.environ.get("STUB_EXIT", "0")))
PY
  chmod +x "$1/claude"
}

test_start_work() {
  section "8u. The launch and the turn script (dispatch 002 steps 2, 4, 5)"
  local ws; ws=$(new_ws ws-start)
  local S="$ws/.workspace/scripts" Y="$ws/.workspace/repos.yml"
  local bare="$SANDBOX/origin-start.git"
  bare_origin "$bare"
  python3 "$S/add-repo.py" "$bare" --name alpha >/dev/null 2>&1
  git -C "$ws/alpha" add -A
  git -C "$ws/alpha" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
    commit -qm "docs(claude): commit-discipline kernel"
  git -C "$ws/alpha" push -q origin main
  git -C "$ws" add -A
  allow_open_runs "$ws" 20; git -C "$ws" add -A
  git -C "$ws" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "workspace: add alpha"

  local stub="$SANDBOX/stub-bin"; write_claude_stub "$stub"
  local log="$SANDBOX/stub.log" gate="$SANDBOX/stub.gate"
  rm -f "$log" "$gate"
  local day; day=$(python3 -c 'import datetime; print(datetime.date.today().isoformat())')
  local rd="$ws/.workspace/runs/$day-alpha-31"
  local brief="$SANDBOX/brief-31.md"
  printf '# Brief\n\nWork on task 31.\n' > "$brief"
  local out rc before

  # --- refusals, before anything is made ---
  before=$(file_hash "$Y")
  # A PATH with no claude on it: python3 and the system tools only.
  local nobin="$SANDBOX/no-claude-bin"; mkdir -p "$nobin"
  ln -sf "$(python3 -c 'import sys; print(sys.executable)')" "$nobin/python3"
  if PATH="$nobin:/usr/bin:/bin" command -v claude >/dev/null 2>&1; then
    skip "start-work refuses with no claude on PATH" "claude is in /usr/bin or /bin"
  else
    assert_fails "start-work refuses with no claude on PATH" \
      env PATH="$nobin:/usr/bin:/bin" python3 "$S/start-work.py" alpha 31 --title T --prompt-file "$brief"
  fi
  assert_fails "start-work refuses with no --title" \
    env PATH="$stub:$PATH" python3 "$S/start-work.py" alpha 31 --prompt-file "$brief"
  assert_fails "start-work refuses with no prompt" \
    env PATH="$stub:$PATH" python3 "$S/start-work.py" alpha 31 --title T
  assert_fails "start-work refuses an empty prompt" \
    env PATH="$stub:$PATH" python3 "$S/start-work.py" alpha 31 --title T --prompt " "
  assert_fails "start-work refuses a task ID with a slash" \
    env PATH="$stub:$PATH" python3 "$S/start-work.py" alpha ../x --title T --prompt p
  assert_fails "start-work refuses an unregistered repo" \
    env PATH="$stub:$PATH" python3 "$S/start-work.py" nosuch 31 --title T --prompt p
  assert_eq "...no refusal touched repos.yml" "$before" "$(file_hash "$Y")"
  assert_no_file "...or made a run directory" "$ws/.workspace/runs"

  # --- the launch returns before turn 1 ends (done-when 8) ---
  local t0 t1
  t0=$(python3 -c 'import time; print(time.time())')
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_LOG="$log" STUB_GATE="$gate" \
        make start-work ARGS="alpha 31 --title 'Add a reset email' --prompt-file $brief" 2>&1); rc=$?
  t1=$(python3 -c 'import time; print(time.time())')
  assert_eq "make start-work exits 0" "0" "$rc"
  assert_eq "...with no mode flag, in branch mode (decision 27)" "branch" "$(run_field "$rd" mode)"
  assert_eq "...and returns while turn 1 is still held open (done-when 8)" "running" \
    "$(run_field "$rd" state)"
  if python3 -c 'import sys; sys.exit(0 if float(sys.argv[2]) - float(sys.argv[1]) < 10 else 1)' "$t0" "$t1"; then
    ok "...in under 10 s, though the turn has not ended"
  else bad "...in under 10 s, though the turn has not ended" "took $t0 -> $t1"; fi
  assert_empty "...and changes no tracked wrapper file (decision 20)" \
    "$(git -C "$ws" status --porcelain)"
  assert_eq "...repos.yml included" "$before" "$(file_hash "$Y")"
  assert_no_grep "...and prints no wrapper files to commit" 'Wrapper files' \
    <(printf '%s\n' "$out")
  assert_grep "...and names run-end as the closing step" \
    "At the end of the run:  make run-end RUN=$day-alpha-31\$" <(printf '%s\n' "$out")
  assert_no_grep "...not remove-worktree, which leaves the run open" 'make remove-worktree' \
    <(printf '%s\n' "$out")

  # done-when 1 (as amended by decision 20): the local list names the
  # worktree <repo>-work-<task>, and links it to this run.
  local wt="$ws/alpha-work-31"
  assert_eq "the local worktree list holds the worktree and its run (done-when 1)" \
    "alpha-work-31 work/31 alpha $day-alpha-31" \
    "$(cd "$S" && python3 -c '
import _runs_lib as R
w = next(w for w in R.read_worktrees() if w["name"] == "alpha-work-31")
print(w["path"], w["branch"], w["parent_repo_path"], w["run"])')"

  # The record before turn 1 ends: the chosen session ID (done-when 3).
  local sid; sid=$(run_field "$rd" session_id)
  if printf '%s' "$sid" | grep -qE '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}$'; then
    ok "status.json holds a UUID session_id before turn 1 ends"
  else bad "status.json holds a UUID session_id before turn 1 ends" "got [$sid]"; fi
  assert_eq "...and the launch-time fields" \
    "alpha 31 Add a reset email work/31 child:alpha:31 1 $(cd "$wt" && pwd -P)" \
    "$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1] + "/status.json"))
print(d["repo"], d["task"], d["title"], d["branch"], d["name"], d["turn"], d["worktree"])' "$rd")"
  assert_eq "turns/1.prompt.md is the brief" "$(cat "$brief")" "$(cat "$rd/turns/1.prompt.md")"

  # The turn script records the claude PID; that process is the stub.
  if wait_for 10 run_has_pid "$rd"; then ok "the turn script writes the claude PID"
  else bad "the turn script writes the claude PID" "pid: $(run_field "$rd" pid)"; fi
  local pid; pid=$(run_field "$rd" pid)
  assert_grep "...and that PID is the live claude process" 'claude' \
    <(ps -p "$pid" -o command= 2>/dev/null)

  # settings.json: claudeMdExcludes, equal to the lister for the worktree, and
  # the deny rules (decision 31).
  local listed got
  listed=$(python3 "$S/parent-instructions.py" list "$wt")
  got=$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(" ".join(sorted(d)))
print("\n".join(d["claudeMdExcludes"]))' "$rd/settings.json" 2>&1)
  assert_eq "settings.json holds claudeMdExcludes, equal to the worktree's lister output, and permissions (no hooks; decisions 22, 31)" \
    "claudeMdExcludes permissions
$listed" "$got"
  assert_eq "...whose deny list refuses git push, git -C <path> push and gh pr merge (decision 31)" \
    "Bash(git push)|Bash(git push *)|Bash(git -C * push)|Bash(git -C * push *)|Bash(gh pr merge)|Bash(gh pr merge *)|permissions:deny" \
    "$(python3 -c '
import json, sys
p = json.load(open(sys.argv[1]))["permissions"]
print("|".join(p["deny"]) + "|permissions:" + " ".join(sorted(p)))' "$rd/settings.json" 2>&1)"
  assert_grep "...which names the wrapper's CLAUDE.md" "^$(cd "$ws" && pwd -P)/CLAUDE\.md\$" \
    <(printf '%s\n' "$listed")

  # The command line the turn script built.
  got=$(python3 -c '
import json, sys
e = json.loads(open(sys.argv[1]).readline())
print(" ".join(e["argv"][:-1]))
print(e["cwd"]); print(e["stdin_tty"], repr(e["stdin"]))
print(e["argv"][-1])' "$log" 2>&1)
  local rdp; rdp=$(cd "$rd" && pwd -P)
  assert_eq "claude runs with the planned flags, from the worktree, stdin from /dev/null" \
    "-p --session-id $sid -n child:alpha:31 --permission-mode auto --output-format json --settings $rdp/settings.json --add-dir $rdp --
$(cd "$wt" && pwd -P)
False ''
$(cat "$brief")" "$got"
  assert_no_grep "...never bypassPermissions" 'bypassPermissions' "$log"

  # Turn 1 ends cleanly: the exit record, in the neutral `waiting` state.
  touch "$gate"
  if wait_for 10 run_not_running "$rd"; then ok "turn 1 ends and the turn script records it"
  else bad "turn 1 ends and the turn script records it" "state: $(run_field "$rd" state)"; fi
  assert_eq "a clean exit: waiting, exit 0, result file, pid null (done-when 5)" \
    "waiting 0 turns/1.json None" \
    "$(echo $(run_field "$rd" state) $(run_field "$rd" exit_code) $(run_field "$rd" result_file) $(run_field "$rd" pid))"
  assert_eq "the JSON result's session_id is status.json's (done-when 3)" "$sid" \
    "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["session_id"])' "$rd/turns/1.json")"
  assert_grep "claude's stderr is kept in turns/1.stderr" '^stub stderr line$' "$rd/turns/1.stderr"
  assert_empty "...and no temporary file is left" "$(find "$rd" -name '.*.tmp')"
  rm -f "$gate"

  # --- one run per repo, task and day ---
  local L="$ws/.workspace/runs/worktrees.json"
  before=$(file_hash "$L")
  assert_fails "a second launch of the same task the same day is refused" \
    env PATH="$stub:$PATH" python3 "$S/start-work.py" alpha 31 --title T --prompt p
  assert_eq "...before add-worktree runs" "$before" "$(file_hash "$L")"

  # --- turn 2 through the same script, resumed (004 reuses it) ---
  printf 'Answer: yes.\n' > "$rd/turns/2.prompt.md"
  : > "$log"
  out=$(cd / && PATH="$stub:$PATH" STUB_LOG="$log" python3 "$S/run-turn.py" \
        --run "$day-alpha-31" --turn 2 --resume 2>&1); rc=$?
  assert_eq "run-turn --resume runs turn 2 in the foreground and exits 0" "0" "$rc"
  assert_eq "...with -r <session_id> and the same settings.json" \
    "-p -r $sid -n child:alpha:31 --permission-mode auto --output-format json --settings $rdp/settings.json --add-dir $rdp -- Answer: yes." \
    "$(python3 -c 'import json, sys; print(" ".join(json.loads(open(sys.argv[1]).readline())["argv"]).strip())' "$log")"
  assert_eq "...and records turn 2" "waiting 2 0 turns/2.json" \
    "$(echo $(run_field "$rd" state) $(run_field "$rd" turn) $(run_field "$rd" exit_code) $(run_field "$rd" result_file))"
  assert_file "...keeping turn 1's result" "$rd/turns/1.json"

  # --- the states of a turn's exit (decision 16) ---
  # start_run <task> <env...> — launch a run with extra stub settings; prints its dir.
  start_run() {
    local task=$1; shift
    (cd "$ws" && env PATH="$stub:$PATH" "$@" \
       python3 "$S/start-work.py" alpha "$task" --title "Task $task" --prompt "go $task" >/dev/null 2>&1)
    printf '%s\n' "$ws/.workspace/runs/$day-alpha-$task"
  }
  local r
  r=$(start_run 42 STUB_EXIT=3); wait_for 10 run_not_running "$r"
  assert_eq "a non-zero exit gives stopped, with its exit code" "stopped 3 None" \
    "$(echo $(run_field "$r" state) $(run_field "$r" exit_code) $(run_field "$r" pid))"
  r=$(start_run 43 STUB_OUT=empty); wait_for 10 run_not_running "$r"
  assert_eq "a clean exit with an empty result gives stopped" "stopped 0" \
    "$(echo $(run_field "$r" state) $(run_field "$r" exit_code))"
  r=$(start_run 44 STUB_OUT=garbage); wait_for 10 run_not_running "$r"
  assert_eq "a clean exit with a non-JSON result gives stopped" "stopped 0" \
    "$(echo $(run_field "$r" state) $(run_field "$r" exit_code))"

  # While a turn runs, the state stays running: no writer sets waiting or
  # finished before the exit record (decision 22).
  r=$(start_run 45 STUB_GATE="$gate"); wait_for 10 run_has_pid "$r"
  sleep 0.3
  assert_eq "while the turn runs: running, no exit code" "running None" \
    "$(echo $(run_field "$r" state) $(run_field "$r" exit_code))"
  touch "$gate"; wait_for 10 run_exited "$r"
  assert_eq "...and the state changes in the exit write" "waiting 0 None" \
    "$(echo $(run_field "$r" state) $(run_field "$r" exit_code) $(run_field "$r" pid))"
  rm -f "$gate"

  # --- the kill case (done-when 6) ---
  r=$(start_run 46 STUB_GATE="$gate"); wait_for 10 run_has_pid "$r"
  kill "$(run_field "$r" pid)"
  if wait_for 10 run_not_running "$r"; then ok "kill on the claude PID ends the turn"
  else bad "kill on the claude PID ends the turn" "state: $(run_field "$r" state)"; fi
  assert_eq "...and leaves state: stopped, exit 143 (128 + SIGTERM), pid null (done-when 6)" \
    "stopped 143 None" \
    "$(echo $(run_field "$r" state) $(run_field "$r" exit_code) $(run_field "$r" pid))"
  # kill on the turn script itself: it passes the signal on, then records.
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_GATE="$gate" \
        python3 "$S/start-work.py" alpha 47 --title T --prompt p 2>&1)
  r="$ws/.workspace/runs/$day-alpha-47"; wait_for 10 run_has_pid "$r"
  local driver; driver=$(printf '%s\n' "$out" | sed -n 's/.*turn script *PID \([0-9]*\).*/\1/p')
  kill "$driver"
  wait_for 10 run_not_running "$r"
  assert_eq "kill on the turn script's PID also leaves stopped, exit 143" "stopped 143 None" \
    "$(echo $(run_field "$r" state) $(run_field "$r" exit_code) $(run_field "$r" pid))"

  # A turn whose claude cannot start: 127, stopped.
  printf 'x\n' > "$rd/turns/3.prompt.md"
  out=$(cd / && PATH="$nobin" python3 "$S/run-turn.py" --run "$day-alpha-31" --turn 3 --resume 2>&1)
  assert_eq "a turn with no claude to start gives stopped, exit 127" "stopped 127 3" \
    "$(echo $(run_field "$rd" state) $(run_field "$rd" exit_code) $(run_field "$rd" turn))"
  assert_fails "run-turn refuses a run with no status.json" \
    python3 "$S/run-turn.py" --run "$day-alpha-99" --turn 1

  # --- make status: a run branch is a note, not a failure (worktree-4) ---
  assert_empty "after seven launches the wrapper's git status is still clean" \
    "$(git -C "$ws" status --porcelain)"
  out=$(cd / && "$S/status.py" --no-verify 2>&1); rc=$?
  assert_eq "status exits 0 when the only finding is a run branch with no upstream" "0" "$rc"
  assert_grep "...it notes the worktree's branch" '^alpha-work-31 +worktree +work/31 +clean, run branch not pushed \(note\)' \
    <(printf '%s\n' "$out")
  assert_grep "...and the same branch in the parent's row" '^alpha +standard +main +clean, run branch not pushed \(note\)' \
    <(printf '%s\n' "$out")
  echo dirt > "$wt/dirt.txt"
  out=$(cd / && "$S/status.py" --no-verify 2>&1); rc=$?
  assert_eq "...but other findings in that row still fail it" "1" "$rc"
  assert_grep "...shown beside the note" '^alpha-work-31 .*dirty, run branch not pushed \(note\)' \
    <(printf '%s\n' "$out")
  rm -f "$wt/dirt.txt"
  out=$(python3 "$S/remove-worktree.py" alpha-work-31 2>&1); rc=$?
  assert_eq "remove-worktree removes the run's worktree" "0" "$rc"
  local t
  for t in 42 43 44 45 46 47; do
    python3 "$S/remove-worktree.py" "alpha-work-$t" >/dev/null 2>&1
  done
  assert_eq "...and the other runs' worktrees go the same way" "[]" \
    "$(cd "$S" && python3 -c 'import _runs_lib as R; print(R.read_worktrees())')"
  assert_empty "...and the wrapper's git status is clean after removal" \
    "$(git -C "$ws" status --porcelain)"
  assert_file "...the run's own record stays" "$rd/status.json"
  out=$(cd / && "$S/status.py" --no-verify -v 2>&1); rc=$?
  assert_eq "once the entry is removed, the kept branches are pending work again" "1" "$rc"
  assert_grep "...shown as no upstream in the parent" "branch 'work/31' has no upstream" \
    <(printf '%s\n' "$out")
}

# ---------------------------------------------------------------------------
# 8v. The end-of-turn state, set by the turn script (dispatch 003, decisions
#     16, 17, 22)
#
# After a clean exit, run-turn.py reads the `result` text of turns/<n>.json
# and applies decision 17: `Status: done` gives finished; anything else gives
# waiting. A non-zero exit or a bad result file gives stopped. There is no
# Stop hook: the stub claude prints the reply it is given as its JSON result,
# and logs the settings.json each turn passed.
# ---------------------------------------------------------------------------
write_reply_stub() { # write_reply_stub <dir>
  mkdir -p "$1"
  cat > "$1/claude" <<'PY'
#!/usr/bin/env python3
# Stub claude: prints STUB_REPLY as the JSON result, or a bad result file.
import json, os, sys
args = sys.argv[1:]
sid = next(args[args.index(f) + 1] for f in ("--session-id", "-r") if f in args)
with open(os.environ["STUB_SETTINGS_LOG"], "a") as f:
    f.write(json.dumps(json.load(open(args[args.index("--settings") + 1]))) + "\n")
out = os.environ.get("STUB_OUT", "json")
reply = os.environ.get("STUB_REPLY", "stub reply")
if out == "json":
    print(json.dumps({"type": "result", "is_error": False, "session_id": sid, "result": reply}))
elif out == "noresult":
    print(json.dumps({"type": "result", "is_error": False, "session_id": sid}))
elif out == "garbage":
    print("not json {")
elif out == "fixture":
    # A recorded turn output (tests/fixtures/turns/), with this session's ID.
    print(open(os.environ["STUB_FIXTURE"]).read().replace("SESSION", sid), end="")
sys.exit(int(os.environ.get("STUB_EXIT", "0")))
PY
  chmod +x "$1/claude"
}

test_turn_end_state() {
  section "8v. The end-of-turn state, set by the turn script (dispatch 003)"
  local ws; ws=$(new_ws ws-turnend)
  local S="$ws/.workspace/scripts"
  local runs="$ws/.workspace/runs" wt="$SANDBOX/turnend-wt"
  mkdir -p "$wt"
  local sid="7d1c2b9e-4a3f-4c6e-8b2d-1e0f9a8c7b6d"
  local stub="$SANDBOX/turnend-stub-bin" slog="$SANDBOX/turnend-settings.log"
  write_reply_stub "$stub"; : > "$slog"

  assert_no_file "stop-hook.py is not emitted (decision 22)" "$S/stop-hook.py"

  local id="2026-11-29-kid-1"
  python3 - "$S" "$runs/$id" "$sid" "$wt" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
R.write_status(sys.argv[2], R.new_status(repo="kid", task="1", title="t",
    worktree=sys.argv[4], branch="work/1", session_id=sys.argv[3]))
PY
  mkdir -p "$runs/$id/turns"
  python3 "$S/parent-instructions.py" run-settings --run "$id" --start "$wt" >/dev/null 2>&1
  assert_eq "the run's settings.json has no hooks key" "False" \
    "$(python3 -c 'import json, sys; print("hooks" in json.load(open(sys.argv[1])))' "$runs/$id/settings.json" 2>&1)"

  # turn_run <reply> [env...] — the next turn of the run, in the foreground.
  local n=0
  turn_run() {
    local reply=$1; shift
    n=$((n + 1))
    printf 'go\n' > "$runs/$id/turns/$n.prompt.md"
    local resume=""; [ "$n" -gt 1 ] && resume="--resume"
    (cd / && env PATH="$stub:$PATH" STUB_SETTINGS_LOG="$slog" STUB_REPLY="$reply" "$@" \
       python3 "$S/run-turn.py" --run "$id" --turn "$n" $resume >/dev/null 2>&1)
  }
  # fields — state, exit code, turn, pid.
  fields() { echo $(run_field "$runs/$id" state) $(run_field "$runs/$id" exit_code) \
                  $(run_field "$runs/$id" turn) $(run_field "$runs/$id" pid); }
  local report='Built it.

### Child report
- **Status:** %s
- **Repo / task:** kid / 1'

  turn_run "$(printf "$report" done)"
  assert_eq "a done report: finished, exit 0, pid null" "finished 0 1 None" "$(fields)"
  assert_succeeds "...and the record is valid, schema 6" python3 -c \
    'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; assert R.read_status(sys.argv[2])["schema"] == 6' \
    "$S" "$runs/$id"
  turn_run "$(printf "$report" blocked)"
  assert_eq "a blocked report on a resumed turn: waiting" "waiting 0 2 None" "$(fields)"
  turn_run "$(printf "$report" needs-decision)"
  assert_eq "a needs-decision report: waiting" "waiting 0 3 None" "$(fields)"
  turn_run "$(printf "$report" done)"
  assert_eq "a later done report moves waiting to finished" "finished 0 4 None" "$(fields)"
  turn_run "All done, no block here."
  assert_eq "no report block: waiting" "waiting 0 5 None" "$(fields)"
  turn_run "$(printf "$report" 'done | blocked | needs-decision')"
  assert_eq "the unfilled template line is not a status: waiting" "waiting 0 6 None" "$(fields)"
  turn_run "$(printf "$report" '`done`')"
  assert_eq "a status in backticks still reads as done" "finished 0 7 None" "$(fields)"
  turn_run "$(printf "$report" done)

Later note.
### Child report
- **Status:** blocked"
  assert_eq "the last report block wins" "waiting 0 8 None" "$(fields)"
  turn_run "$(printf "$report" done)" STUB_OUT=noresult
  assert_eq "a JSON result with no result text: waiting, as no block" "waiting 0 9 None" "$(fields)"

  # Bad result files and bad exits give stopped, whatever the report says
  # (decision 16).
  turn_run "$(printf "$report" done)" STUB_OUT=garbage
  assert_eq "a non-JSON result file: stopped" "stopped 0 10 None" "$(fields)"
  turn_run "$(printf "$report" done)" STUB_OUT=empty
  assert_eq "an empty result file: stopped" "stopped 0 11 None" "$(fields)"
  turn_run "$(printf "$report" done)" STUB_EXIT=1
  assert_eq "a done report with a non-zero exit: stopped" "stopped 1 12 None" "$(fields)"

  assert_eq "all 12 turns passed the run's settings.json" "12" "$(wc -l < "$slog" | tr -d ' ')"
  assert_eq "...and none of them had a hooks key" "0" "$(grep -c '"hooks"' "$slog" | tr -d ' ')"
  assert_no_file "no hook.log is written" "$runs/$id/hook.log"
  assert_empty "no temporary file is left in the run" "$(find "$runs/$id" -name '.*.tmp')"
}

# ---------------------------------------------------------------------------
# 8w. Run status, questions and replies (dispatch 004)
#
# The reader (_runs_reader.py) lists every run directory from its status.json
# and adds the live view from `claude agents --json`. runs.py prints it
# (`make runs`, `make run-status`); run-reply.py sends a reply as the next
# turn (`make run-reply`). `claude` is a STUB: `claude agents --json` prints
# the file STUB_AGENTS names; a turn logs its argv, waits while STUB_GATE is
# absent, and prints STUB_REPLY as its JSON result.
# ---------------------------------------------------------------------------
write_dispatch_stub() { # write_dispatch_stub <dir>
  mkdir -p "$1"
  cat > "$1/claude" <<'PY'
#!/usr/bin/env python3
# Stub claude for the status and reply tests: no network, no tokens.
import json, os, signal, sys, time
args = sys.argv[1:]
if os.environ.get("STUB_IGNORE_TERM"):
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
if args[:1] == ["agents"]:
    src = os.environ.get("STUB_AGENTS")
    print(open(src).read() if src and os.path.exists(src) else "[]")
    sys.exit(0)
log = os.environ.get("STUB_LOG")
if log:
    with open(log, "a") as f:
        f.write(json.dumps({"argv": args, "cwd": os.getcwd()}) + "\n")
gate = os.environ.get("STUB_GATE")
while gate and not os.path.exists(gate):
    time.sleep(0.05)
sid = next(args[args.index(f) + 1] for f in ("--session-id", "-r") if f in args)
print(json.dumps({"type": "result", "is_error": False, "session_id": sid,
                  "result": os.environ.get("STUB_REPLY", "stub reply")}))
sys.exit(0)
PY
  chmod +x "$1/claude"
}

test_run_status_and_reply() {
  section "8w. Run status, questions and replies (dispatch 004)"
  local ws; ws=$(new_ws ws-runs)
  local S="$ws/.workspace/scripts" runs="$ws/.workspace/runs"
  local stub="$SANDBOX/runs-stub-bin"; write_dispatch_stub "$stub"
  local log="$SANDBOX/runs-stub.log" gate="$SANDBOX/runs-stub.gate"
  local agents="$SANDBOX/runs-agents.json"
  rm -f "$log" "$gate"; printf '[]\n' > "$agents"
  local nobin="$SANDBOX/runs-no-claude-bin"; mkdir -p "$nobin"
  ln -sf "$(python3 -c 'import sys; print(sys.executable)')" "$nobin/python3"
  local out rc

  # An empty workspace: no runs yet, and no runs folder.
  out=$(cd "$ws" && PATH="$stub:$PATH" make runs 2>&1); rc=$?
  assert_eq "make runs with no runs exits 0" "0" "$rc"
  assert_grep "...and says so" '^no runs in ' <(printf '%s\n' "$out")

  # mkrun <id> <task> — a run record with its own worktree folder and
  # settings.json; prints the session ID.
  mkrun() {
    local id=$1 task=$2 wt="$SANDBOX/runs-wt-$2"
    mkdir -p "$wt" "$runs/$id/turns"
    python3 "$S/parent-instructions.py" run-settings --run "$id" --start "$wt" >/dev/null 2>&1
    python3 - "$S" "$runs/$id" "$task" "$wt" <<'PY'
import sys, uuid; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
sid = str(uuid.uuid4())
R.write_status(sys.argv[2], R.new_status(repo="kid", task=sys.argv[3],
    title=f"Task {sys.argv[3]} with a title", worktree=sys.argv[4],
    branch=f"work/{sys.argv[3]}", session_id=sid))
print(sid)
PY
  }
  # turn1 <id> <reply> [env...] — run turn 1 in the foreground with the stub.
  turn1() {
    local id=$1 reply=$2; shift 2
    printf 'go\n' > "$runs/$id/turns/1.prompt.md"
    (cd / && env PATH="$stub:$PATH" STUB_REPLY="$reply" "$@" \
       python3 "$S/run-turn.py" --run "$id" --turn 1 >/dev/null 2>&1)
  }
  local question='I need a decision.

Should the reset link expire after 1 hour or 24 hours?

### Child report
- **Status:** needs-decision'

  # A: finished.  B: waiting, with a question.  C: running, live.
  # D: running with a dead PID (mismatch).  E: running, no PID, old (mismatch).
  # F: an unreadable record.
  local A=2026-11-01-kid-a B=2026-11-02-kid-b C=2026-11-03-kid-c
  local D=2026-11-04-kid-d E=2026-11-05-kid-e F=2026-11-06-kid-f
  local sidA sidB sidC sidD sidE
  sidA=$(mkrun $A a); turn1 $A "$(printf 'Done.\n\n### Child report\n- **Status:** done')"
  sidB=$(mkrun $B b); turn1 $B "$question"
  sidC=$(mkrun $C c)
  printf 'go\n' > "$runs/$C/turns/1.prompt.md"
  (cd / && PATH="$stub:$PATH" STUB_GATE="$gate" STUB_LOG="$log" \
     python3 "$S/run-turn.py" --run "$C" --turn 1 >/dev/null 2>&1 &)
  wait_for 10 run_has_pid "$runs/$C"
  local pidC; pidC=$(run_field "$runs/$C" pid)
  sidD=$(mkrun $D d)
  local dead; dead=$(python3 -c 'import os; print(os.getpid())')
  python3 - "$S" "$runs/$D" "$dead" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
R.turn_started(sys.argv[2], 1, int(sys.argv[3]))
PY
  sidE=$(mkrun $E e)
  python3 - "$runs/$E/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["updated_at"] = "2026-11-05T00:00:00+00:00"
open(sys.argv[1], "w").write(json.dumps(d))
PY
  mkdir -p "$runs/$F"; printf '{"schema": 1}\n' > "$runs/$F/status.json"
  assert_eq "fixture: A finished, B waiting, C running" "finished waiting running" \
    "$(echo $(run_field "$runs/$A" state) $(run_field "$runs/$B" state) $(run_field "$runs/$C" state))"

  # The live view: C under its session ID with PID 4242. A second entry has
  # B's name but another session (the same task on another day): no match.
  printf '[{"name": "child:kid:c", "sessionId": "%s", "pid": 4242, "status": "busy"},
           {"name": "child:kid:b", "sessionId": "00000000-0000-4000-8000-000000000000", "pid": 999, "status": "busy"}]\n' \
    "$sidC" > "$agents"

  local hashes; hashes=$(cat "$runs"/*/status.json | file_hash /dev/stdin)
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" make runs 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make runs exits 0" "0" "$rc"
  assert_grep "it names the live view as the source" '^live view: claude agents --json$' <(printf '%s\n' "$out")
  assert_grep "it lists the columns" '^RUN +REPO +TASK +TITLE +STATE +TURN +AGE +PID$' <(printf '%s\n' "$out")
  assert_grep "an exited finished run is listed (done-when 1)" "^$A +kid +a +Task a with a title +finished +1 +[0-9]+[smhd] +-$" <(printf '%s\n' "$out")
  assert_grep "an exited waiting run is listed, with no PID from another day's run" "^$B +kid +b .* waiting +1 +[0-9]+[smhd] +-$" <(printf '%s\n' "$out")
  assert_grep "a running run shows its PID from the live view (done-when 2)" "^$C +kid +c .* running +1 +[0-9]+[smhd] +4242$" <(printf '%s\n' "$out")
  assert_grep "a running run with a dead PID is a mismatch (done-when 6)" "^$D .* running +1 .* MISMATCH$" <(printf '%s\n' "$out")
  assert_grep "...with the reason" "^$D: mismatch: .*PID $dead is gone" <(printf '%s\n' "$out")
  assert_grep "an old running run with no PID is a mismatch too" "^$E .* running .* MISMATCH$" <(printf '%s\n' "$out")
  assert_grep "the old run's age is in days" "^$E .* running +1 +[0-9]+d " <(printf '%s\n' "$out")
  assert_grep "an unreadable record is listed, not fatal" "^$F +- +- +\(unreadable" <(printf '%s\n' "$out")
  assert_eq "the reader rewrites no status.json" "$hashes" "$(cat "$runs"/*/status.json | file_hash /dev/stdin)"

  # --json: the reader's output for 011.
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" make runs ARGS="--json" 2>&1); rc=$?
  assert_eq "make runs ARGS=--json exits 0" "0" "$rc"
  assert_eq "--json: one entry per run, with state, live PID, mismatch and the whole record" \
"reader 1 live True None
$A finished None False False a
$B waiting None False False b
$C running 4242 True False c
$D running None False True d
$E running None False True e
$F None None False False None" \
    "$(printf '%s' "$out" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("reader", d["reader_schema"], "live", d["live_view"]["available"], d["live_view"]["error"])
for r in d["runs"]:
    s = r["status"] or {}
    print(r["id"], s.get("state"), (r["live"] or {}).get("pid"), r["running_now"], r["mismatch"], s.get("task"))' 2>&1)"
  assert_eq "--json: the record is the whole status.json, and the age is a number" "True True True" \
    "$(printf '%s' "$out" | python3 -c '
import json, sys
sys.path.insert(0, sys.argv[1]); import _runs_lib as R
r = json.load(sys.stdin)["runs"][0]
print(sorted(r["status"]) == sorted(R.FIELD_NAMES), isinstance(r["age_seconds"], int), r["error"] is None)' "$S" 2>&1)"

  # No claude on PATH: the records still list, the live view is unavailable,
  # and the PID check still finds C's live stub process.
  out=$(cd "$ws" && PATH="$nobin:/usr/bin:/bin" make runs 2>&1); rc=$?
  assert_eq "with no claude on PATH, make runs still exits 0" "0" "$rc"
  assert_grep "...says the live view is unavailable, and why" '^live view: unavailable \(`claude` is not on PATH\)' <(printf '%s\n' "$out")
  assert_grep "...still lists the exited runs" "^$A .* finished " <(printf '%s\n' "$out")
  assert_grep "...and shows C's PID from the record, checked live" "^$C .* running +1 +[0-9]+[smhd] +$pidC$" <(printf '%s\n' "$out")
  assert_grep "...and D is still a mismatch" "^$D .* MISMATCH$" <(printf '%s\n' "$out")
  out=$(cd "$ws" && PATH="$nobin:/usr/bin:/bin" make runs ARGS="--json" 2>&1)
  assert_eq "...and --json says available: false, with C live from its PID" "False pid" \
    "$(printf '%s' "$out" | python3 -c '
import json, sys
d = json.load(sys.stdin); c = [r for r in d["runs"] if r["id"] == sys.argv[1]][0]
print(d["live_view"]["available"], c["live"]["source"])' "$C" 2>&1)"

  # make run-status: the record, the question, the turn files (done-when 3).
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" make run-status RUN=$B 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make run-status exits 0" "0" "$rc"
  assert_grep "it prints the whole record" "^  session_id +$sidB$" <(printf '%s\n' "$out")
  assert_grep "...every field" '^  result_file +turns/1\.json$' <(printf '%s\n' "$out")
  assert_grep "a waiting run shows the last turn's question text (done-when 3)" \
    '^Should the reset link expire after 1 hour or 24 hours\?$' <(printf '%s\n' "$out")
  assert_grep "...labelled as the question" '^question \(the last turn.s result\), turns/1\.json:$' <(printf '%s\n' "$out")
  assert_grep "it lists the turn files with their paths" "^ +1 +result +$runs/$B/turns/1\.json$" <(printf '%s\n' "$out")
  assert_grep "...the prompt too" "^ +1 +prompt +$runs/$B/turns/1\.prompt\.md$" <(printf '%s\n' "$out")
  assert_grep "...and how to reply" "make run-reply RUN=$B FILE=" <(printf '%s\n' "$out")
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-status RUN=$A 2>&1)
  assert_grep "a finished run shows its result text" '^Done\.$' <(printf '%s\n' "$out")
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" make run-status RUN=$D 2>&1)
  assert_grep "a mismatch run says so" '^running now: no\. MISMATCH: ' <(printf '%s\n' "$out")
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" make run-status RUN=$C ARGS=--json 2>&1)
  assert_eq "run-status --json: the live PID, and no result text while it runs" "4242 None" \
    "$(printf '%s' "$out" | python3 -c 'import json, sys; d = json.load(sys.stdin); print(d["live"]["pid"], d["result_text"])' 2>&1)"
  assert_fails "make run-status refuses an unknown run" sh -c "cd '$ws' && make run-status RUN=2026-01-01-kid-zz"
  assert_fails "make run-status refuses no RUN" sh -c "cd '$ws' && make run-status"

  # --- run-reply refusals: non-zero, nothing written or started ---
  local reply="$SANDBOX/runs-reply.md"
  printf 'Use 1 hour.\nIt is "safer" — and costs $0.\n' > "$reply"
  : > "$log"
  refused_unchanged() { # refused_unchanged <label> <run-id> [env...]
    local label=$1 id=$2; shift 2
    local h0 n0 r
    h0=$(file_hash "$runs/$id/status.json"); n0=$(ls "$runs/$id/turns" | wc -l)
    out=$(cd "$ws" && env PATH="$stub:$PATH" STUB_LOG="$log" "$@" make run-reply RUN=$id FILE="$reply" 2>&1); r=$?
    if [ "$r" -ne 0 ]; then ok "$label: exits non-zero"; else bad "$label: exits non-zero" "$out"; fi
    assert_eq "...and changes nothing in the run" "$h0 $n0" \
      "$(file_hash "$runs/$id/status.json") $(ls "$runs/$id/turns" | wc -l)"
  }
  refused_unchanged "run-reply on a running run (done-when 5)" $C
  assert_grep "...and says why" 'refused: run .* is running' <(printf '%s\n' "$out")
  refused_unchanged "run-reply on a mismatch run (still running in the record)" $D
  mv "$SANDBOX/runs-wt-a" "$SANDBOX/runs-wt-a.gone"
  refused_unchanged "run-reply when the worktree is gone" $A
  assert_grep "...and says why" 'worktree .* is gone' <(printf '%s\n' "$out")
  mv "$SANDBOX/runs-wt-a.gone" "$SANDBOX/runs-wt-a"
  refused_unchanged "run-reply with no claude on PATH" $B PATH="$nobin:/usr/bin:/bin"
  : > "$SANDBOX/runs-empty.md"
  assert_fails "run-reply refuses an empty reply" \
    sh -c "cd '$ws' && PATH='$stub:$PATH' make run-reply RUN=$B FILE='$SANDBOX/runs-empty.md'"
  assert_fails "run-reply refuses a missing FILE" sh -c "cd '$ws' && make run-reply RUN=$B"
  assert_fails "run-reply refuses an unknown run" \
    sh -c "cd '$ws' && PATH='$stub:$PATH' make run-reply RUN=2026-01-01-kid-zz FILE='$reply'"
  assert_eq "...no refused reply started a claude turn" "0" "$(wc -l < "$log" | tr -d ' ')"
  assert_no_file "...or wrote turn 2's prompt" "$runs/$B/turns/2.prompt.md"

  # --- a reply: turn 2, resumed, in the background (done-when 4, offline) ---
  local t0 t1
  t0=$(python3 -c 'import time; print(time.time())')
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_LOG="$log" STUB_GATE="$gate" STUB_REPLY="$(printf 'Ok.\n\n### Child report\n- **Status:** done')" \
        make run-reply RUN=$B FILE="$reply" 2>&1); rc=$?
  t1=$(python3 -c 'import time; print(time.time())')
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make run-reply exits 0" "0" "$rc"
  if python3 -c 'import sys; sys.exit(0 if float(sys.argv[2]) - float(sys.argv[1]) < 10 else 1)' "$t0" "$t1"; then
    ok "...and returns at once, while turn 2 is held open"
  else bad "...and returns at once, while turn 2 is held open" "took $t0 -> $t1"; fi
  assert_eq "the record says running, turn 2, at once" "running 2" \
    "$(echo $(run_field "$runs/$B" state) $(run_field "$runs/$B" turn))"
  if cmp -s "$reply" "$runs/$B/turns/2.prompt.md"; then ok "turns/2.prompt.md is the reply, byte for byte (quotes, \$)"
  else bad "turns/2.prompt.md is the reply, byte for byte" "$(cat "$runs/$B/turns/2.prompt.md")"; fi
  if wait_for 10 run_has_pid "$runs/$B"; then ok "the turn script records turn 2's PID"
  else bad "the turn script records turn 2's PID" "pid: $(run_field "$runs/$B" pid)"; fi
  local rdp wtp; rdp=$(cd "$runs/$B" && pwd -P); wtp=$(cd "$SANDBOX/runs-wt-b" && pwd -P)
  assert_eq "turn 2 resumes the session with the same settings.json, from the worktree" \
    "-p -r $sidB -n child:kid:b --permission-mode auto --output-format json --settings $rdp/settings.json --add-dir $rdp
$wtp" \
    "$(python3 -c '
import json, sys
e = json.loads(open(sys.argv[1]).readline())
print(" ".join(e["argv"][:e["argv"].index("--")])); print(e["cwd"])' "$log" 2>&1)"

  # A second reply while turn 2 runs is refused (open question 12).
  local h0; h0=$(file_hash "$runs/$B/status.json")
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-reply RUN=$B FILE="$reply" 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then ok "a second reply while turn 2 runs exits non-zero (open question 12)"
  else bad "a second reply while turn 2 runs exits non-zero (open question 12)" "$out"; fi
  assert_no_file "...and writes no turn 3 prompt" "$runs/$B/turns/3.prompt.md"
  assert_eq "...and leaves the record as it was" "$h0" "$(file_hash "$runs/$B/status.json")"

  touch "$gate"
  wait_for 10 run_not_running "$runs/$B"
  assert_eq "turn 2 ends: finished on a done report, exit 0, pid null" "finished 2 0 None" \
    "$(echo $(run_field "$runs/$B" state) $(run_field "$runs/$B" turn) $(run_field "$runs/$B" exit_code) $(run_field "$runs/$B" pid))"
  assert_eq "turn 2's JSON session_id equals status.json's (done-when 4)" "$sidB" \
    "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["session_id"])' "$runs/$B/turns/2.json" 2>&1)"
  assert_file "turn 1's result is kept" "$runs/$B/turns/1.json"

  # FILE=- reads the reply from stdin.
  printf 'Next: add a test.\n' | (cd "$ws" && PATH="$stub:$PATH" make run-reply RUN=$A FILE=- >/dev/null 2>&1); rc=$?
  assert_eq "make run-reply FILE=- reads stdin and exits 0" "0" "$rc"
  assert_eq "...writing it as turn 2's prompt" "Next: add a test." "$(cat "$runs/$A/turns/2.prompt.md" 2>&1)"
  wait_for 10 run_not_running "$runs/$A"
  assert_eq "...and runs turn 2" "2 0" "$(echo $(run_field "$runs/$A" turn) $(run_field "$runs/$A" exit_code))"

  rm -f "$gate"
  wait_for 10 run_not_running "$runs/$C"  # C's held turn ended with the gate
  assert_empty "the status verbs leave no temporary file" "$(find "$runs" -name '.*.tmp')"
  assert_empty "...and the wrapper's git status is clean" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 8x. End of run, stuck runs, and cleanup (dispatch 005, decision 24)
#
# run-end.py removes a run's worktree through remove-worktree.py (dirty
# refused, branch kept) and sets `ended_at`; the run folder stays. run-stop.py
# clears a MISMATCH to `stopped` and never kills anything. runs-clean.py
# deletes ended folders past the retention period, and only lists without
# --yes. `claude` is the 8w STUB.
# ---------------------------------------------------------------------------
test_run_end() {
  section "8x. End of run, stuck runs, and cleanup (dispatch 005)"
  local ws; ws=$(new_ws ws-end)
  local S="$ws/.workspace/scripts" runs="$ws/.workspace/runs"
  local bare="$SANDBOX/origin-end.git"
  allow_open_runs "$ws" 20
  bare_origin "$bare"
  python3 "$S/add-repo.py" "$bare" --name alpha >/dev/null 2>&1
  git -C "$ws/alpha" add -A
  git -C "$ws/alpha" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
    commit -qm "docs(claude): commit-discipline kernel"
  git -C "$ws/alpha" push -q origin main
  git -C "$ws" add -A
  git -C "$ws" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "workspace: add alpha"
  local head0; head0=$(git -C "$ws" rev-parse HEAD)

  local stub="$SANDBOX/end-stub-bin"; write_dispatch_stub "$stub"
  local gate="$SANDBOX/end-stub.gate"; rm -f "$gate"
  local done_reply; done_reply=$(printf 'Done.\n\n### Child report\n- **Status:** done')
  local day; day=$(python3 -c 'import datetime; print(datetime.date.today().isoformat())')
  local R1="$day-alpha-41" R2="$day-alpha-42" R3="$day-alpha-43"
  local out rc h0

  launch() { # launch <task> [env...]
    local task=$1; shift
    (cd "$ws" && env PATH="$stub:$PATH" STUB_REPLY="$done_reply" "$@" \
       python3 "$S/start-work.py" alpha "$task" --title "Task $task" --prompt "go" >/dev/null 2>&1)
  }
  launch 41; launch 42
  launch 43 STUB_GATE="$gate"
  wait_for 10 run_not_running "$runs/$R1"; wait_for 10 run_not_running "$runs/$R2"
  wait_for 10 run_has_pid "$runs/$R3"
  assert_eq "fixture: two finished runs and one held running" "finished finished running" \
    "$(echo $(run_field "$runs/$R1" state) $(run_field "$runs/$R2" state) $(run_field "$runs/$R3" state))"
  assert_eq "fixture: new records are schema 6, branch mode, not ended" "6 branch None" \
    "$(echo $(run_field "$runs/$R1" schema) $(run_field "$runs/$R1" mode) $(run_field "$runs/$R1" ended_at))"

  # --- run-end refusals: non-zero, nothing changed ---
  h0=$(file_hash "$runs/$R3/status.json")
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$R3 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then ok "run-end on a running run exits non-zero"; else bad "run-end on a running run exits non-zero" "$out"; fi
  assert_grep "...and says why" 'refused: run .* is running' <(printf '%s\n' "$out")
  assert_eq "...and changes nothing in the record" "$h0" "$(file_hash "$runs/$R3/status.json")"
  assert_file "...or the worktree" "$ws/alpha-work-43/.git"

  # run-stop on a run with a live process is refused, and kills nothing.
  local pid3; pid3=$(run_field "$runs/$R3" pid)
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-stop RUN=$R3 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then ok "run-stop on a live run exits non-zero"; else bad "run-stop on a live run exits non-zero" "$out"; fi
  assert_grep "...and says it never kills" 'never kills' <(printf '%s\n' "$out")
  assert_succeeds "...and the turn's process is still alive" kill -0 "$pid3"
  assert_eq "...and the record still says running" "running $h0" \
    "$(run_field "$runs/$R3" state) $(file_hash "$runs/$R3/status.json")"
  touch "$gate"; wait_for 10 run_not_running "$runs/$R3"; rm -f "$gate"

  printf 'scratch\n' > "$ws/alpha-work-42/scratch.txt"
  h0=$(file_hash "$runs/$R2/status.json")
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$R2 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then ok "run-end with a dirty worktree exits non-zero"; else bad "run-end with a dirty worktree exits non-zero" "$out"; fi
  assert_grep "...remove-worktree says dirty" 'dirty' <(printf '%s\n' "$out")
  assert_eq "...the record is not marked ended" "$h0" "$(file_hash "$runs/$R2/status.json")"
  assert_file "...the worktree stays" "$ws/alpha-work-42/scratch.txt"
  assert_grep "...and so does its local entry" '"name": "alpha-work-42"' "$runs/worktrees.json"
  rm -f "$ws/alpha-work-42/scratch.txt"
  assert_fails "run-end refuses an unknown run" sh -c "cd '$ws' && make run-end RUN=2026-01-01-alpha-zz"
  assert_fails "run-end refuses no RUN" sh -c "cd '$ws' && make run-end"

  # --- run-end: the worktree goes, the branch and the folder stay ---
  local tracked0; tracked0=$(git -C "$ws" ls-files -s | file_hash /dev/stdin)
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$R1 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make run-end exits 0" "0" "$rc"
  assert_no_file "the worktree folder is removed" "$ws/alpha-work-41"
  assert_no_grep "...its local entry is gone" '"name": "alpha-work-41"' "$runs/worktrees.json"
  assert_grep "...the other runs' entries stay" '"name": "alpha-work-42"' "$runs/worktrees.json"
  assert_succeeds "...the branch is kept in the parent repo" git -C "$ws/alpha" rev-parse --verify -q refs/heads/work/41
  assert_file "...the run folder is kept, with its turn files" "$runs/$R1/turns/1.prompt.md"
  assert_eq "the record keeps its state and gets ended_at" "finished True" \
    "$(run_field "$runs/$R1" state) $([ "$(run_field "$runs/$R1" ended_at)" != None ] && echo True || echo False)"
  assert_empty "ending a run changes no tracked wrapper file (decision 20)" "$(git -C "$ws" status --porcelain)"
  assert_eq "...the index and HEAD are as they were" "$tracked0 $head0" \
    "$(git -C "$ws" ls-files -s | file_hash /dev/stdin) $(git -C "$ws" rev-parse HEAD)"
  assert_eq "...and nothing was merged into main or pushed (decision 3)" \
    "$(git -C "$ws/alpha" rev-parse origin/main) $(git -C "$ws/alpha" rev-parse origin/main) False" \
    "$(git -C "$bare" rev-parse main) $(git -C "$ws/alpha" rev-parse main) $(git -C "$bare" rev-parse -q --verify refs/heads/work/41 >/dev/null && echo True || echo False)"
  h0=$(file_hash "$runs/$R1/status.json")
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$R1 2>&1); rc=$?
  assert_eq "a second run-end exits 0 and changes nothing" "0 $h0" "$rc $(file_hash "$runs/$R1/status.json")"
  assert_grep "...and says it already ended" 'already ended' <(printf '%s\n' "$out")
  printf 'more\n' > "$SANDBOX/end-reply.md"
  assert_fails "run-reply refuses an ended run" \
    sh -c "cd '$ws' && PATH='$stub:$PATH' make run-reply RUN=$R1 FILE='$SANDBOX/end-reply.md'"
  assert_no_file "...and writes no turn 2 prompt" "$runs/$R1/turns/2.prompt.md"

  # --- make runs hides ended runs unless --all ---
  out=$(cd "$ws" && PATH="$stub:$PATH" make runs 2>&1)
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_no_grep "make runs hides the ended run" "^$R1 " <(printf '%s\n' "$out")
  assert_grep "...lists the open ones" "^$R2 +alpha +42 .* finished " <(printf '%s\n' "$out")
  assert_grep "...and says how many are hidden" '^1 ended run\(s\) hidden; show them with: make runs ARGS=--all$' <(printf '%s\n' "$out")
  out=$(cd "$ws" && PATH="$stub:$PATH" make runs ARGS=--all 2>&1)
  assert_grep "make runs ARGS=--all shows it, marked ended" "^$R1 +alpha +41 .* finished/ended +1 " <(printf '%s\n' "$out")
  out=$(cd "$ws" && PATH="$stub:$PATH" make runs ARGS=--json 2>&1)
  assert_eq "--json hides it and counts it" "False 1 False" \
    "$(printf '%s' "$out" | python3 -c '
import json, sys; d = json.load(sys.stdin)
print(any(r["id"] == sys.argv[1] for r in d["runs"]), d["hidden_ended"], d["include_ended"])' "$R1" 2>&1)"
  out=$(cd "$ws" && PATH="$stub:$PATH" make runs ARGS="--all --json" 2>&1)
  assert_eq "--all --json shows it, with ended and ended_at" "True 0 True" \
    "$(printf '%s' "$out" | python3 -c '
import json, sys; d = json.load(sys.stdin)
r = [r for r in d["runs"] if r["id"] == sys.argv[1]][0]
print(d["include_ended"], d["hidden_ended"], r["ended"] and r["ended_at"] is not None)' "$R1" 2>&1)"
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-status RUN=$R1 2>&1)
  assert_grep "make run-status says the run ended and the branch was kept" '^ended: yes, at .* the branch work/41 was kept\.$' <(printf '%s\n' "$out")
  assert_no_grep "...and offers no reply" 'reply with:' <(printf '%s\n' "$out")

  # --- run-stop clears a MISMATCH, refuses a live process, kills nothing ---
  local M="$day-alpha-51" L="$day-alpha-52"
  mkstuck() { # mkstuck <id> <task>: a running record with a dead PID; prints the session ID
    mkdir -p "$runs/$1/turns" "$SANDBOX/end-wt-$2"
    python3 - "$S" "$runs/$1" "$2" "$SANDBOX/end-wt-$2" <<'PY'
import os, sys, uuid; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
sid = str(uuid.uuid4())
R.write_status(sys.argv[2], R.new_status(repo="alpha", task=sys.argv[3], title="Stuck",
    worktree=sys.argv[4], branch="work/" + sys.argv[3], session_id=sid))
R.turn_started(sys.argv[2], 1, os.getpid())  # this process exits now: a dead PID
print(sid)
PY
  }
  mkstuck $M 51 >/dev/null
  local sidL; sidL=$(mkstuck $L 52)
  out=$(cd "$ws" && PATH="$stub:$PATH" make runs 2>&1)
  assert_grep "fixture: the stuck run is a MISMATCH, with the clearing verb named" \
    "^$M: mismatch: .*make run-stop RUN=$M$" <(printf '%s\n' "$out")
  # A process whose command line holds L's session ID: the turn is still alive.
  python3 -c 'import time; time.sleep(60)' "$sidL" >/dev/null 2>&1 &
  local alive=$!
  wait_for 5 sh -c "ps -p $alive -o command= | grep -q '$sidL'"
  h0=$(file_hash "$runs/$L/status.json")
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-stop RUN=$L 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then ok "run-stop with a live process of the run exits non-zero"; else bad "run-stop with a live process of the run exits non-zero" "$out"; fi
  assert_grep "...names the process" "still alive \(PID $alive" <(printf '%s\n' "$out")
  assert_eq "...leaves the record as it was" "$h0" "$(file_hash "$runs/$L/status.json")"
  assert_succeeds "...and kills nothing" kill -0 "$alive"
  kill "$alive" 2>/dev/null; wait "$alive" 2>/dev/null
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-stop RUN=$M 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make run-stop on a mismatch exits 0" "0" "$rc"
  assert_eq "...the record says stopped, pid null, exit code unknown (decision 16)" "stopped None None 1" \
    "$(echo $(run_field "$runs/$M" state) $(run_field "$runs/$M" pid) $(run_field "$runs/$M" exit_code) $(run_field "$runs/$M" turn))"
  out=$(cd "$ws" && PATH="$stub:$PATH" make runs 2>&1)
  assert_no_grep "...and make runs no longer shows it as a mismatch" "^$M .*MISMATCH" <(printf '%s\n' "$out")
  assert_fails "run-stop refuses a run that is not running" sh -c "cd '$ws' && PATH='$stub:$PATH' make run-stop RUN=$M"
  assert_fails "run-stop refuses no RUN" sh -c "cd '$ws' && make run-stop"
  # M has no listed worktree. With its folder still on disk, run-end refuses;
  # once the folder is gone, it ends the run with nothing to remove.
  assert_fails "run-end refuses an unlisted worktree that is still on disk" \
    sh -c "cd '$ws' && PATH='$stub:$PATH' make run-end RUN=$M"
  rmdir "$SANDBOX/end-wt-51"
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$M 2>&1); rc=$?
  assert_eq "...and ends it once the folder is gone" "0 stopped" "$rc $(run_field "$runs/$M" state)"

  # --- run-stop --kill stops a runaway run by its recorded PIDs (decision 32) ---
  local K="$day-alpha-44" KH="$day-alpha-45" kgate="$SANDBOX/end-never.gate"; rm -f "$kgate"
  launch 44 STUB_GATE="$kgate"
  wait_for 10 run_has_pid "$runs/$K"
  local kpid ktpid; kpid=$(run_field "$runs/$K" pid); ktpid=$(run_field "$runs/$K" turn_pid)
  assert_grep "the turn script records its own PID as turn_pid" \
    "run-turn\.py --run $K " <(ps -p "$ktpid" -o command= 2>/dev/null)
  # A decoy whose command line matches the run by name: --kill must not touch it.
  python3 -c 'import time; time.sleep(60)' run-turn.py --run "$K" "$(run_field "$runs/$K" session_id)" >/dev/null 2>&1 &
  local decoy=$!
  wait_for 5 sh -c "ps -p $decoy -o command= | grep -q 'run-turn.py --run $K'"
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-stop RUN=$K 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then ok "run-stop without --kill still refuses a live run"; else bad "run-stop without --kill still refuses a live run" "$out"; fi
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-stop RUN=$K ARGS=--kill 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make run-stop ARGS=--kill on a running run exits 0" "0" "$rc"
  assert_grep "...names the turn script it stopped" "stopped PID $ktpid \(turn script\) with SIGTERM" <(printf '%s\n' "$out")
  assert_grep "...and the claude process" "stopped PID $kpid \(claude\) with SIGTERM" <(printf '%s\n' "$out")
  assert_fails "...the turn script is gone" kill -0 "$ktpid"
  assert_fails "...claude is gone" kill -0 "$kpid"
  assert_eq "...the record says stopped, exit 143 (SIGTERM), both PIDs null" "stopped 143 None None" \
    "$(echo $(run_field "$runs/$K" state) $(run_field "$runs/$K" exit_code) $(run_field "$runs/$K" pid) $(run_field "$runs/$K" turn_pid))"
  assert_succeeds "...and a process that only matches the run by name is untouched" kill -0 "$decoy"
  kill "$decoy" 2>/dev/null; wait "$decoy" 2>/dev/null
  assert_fails "run-stop --kill refuses a run that is not running" \
    sh -c "cd '$ws' && PATH='$stub:$PATH' make run-stop RUN=$K ARGS=--kill"

  # A child that ignores SIGTERM gets SIGKILL after --wait.
  launch 45 STUB_GATE="$kgate" STUB_IGNORE_TERM=1
  wait_for 10 run_has_pid "$runs/$KH"
  kpid=$(run_field "$runs/$KH" pid); ktpid=$(run_field "$runs/$KH" turn_pid)
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-stop RUN=$KH ARGS="--kill --wait 1" 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "run-stop --kill on a child that ignores SIGTERM exits 0" "0" "$rc"
  assert_grep "...and sends SIGKILL after --wait" "stopped PID $kpid \(claude\) with SIGKILL" <(printf '%s\n' "$out")
  assert_fails "...claude is gone" kill -0 "$kpid"
  assert_fails "...the turn script is gone" kill -0 "$ktpid"
  assert_eq "...and the record says stopped, both PIDs null" "stopped None None" \
    "$(echo $(run_field "$runs/$KH" state) $(run_field "$runs/$KH" pid) $(run_field "$runs/$KH" turn_pid))"

  # A recorded turn_pid that now belongs to another process (a reused PID) is
  # not killed: --kill finds no live process of the run and clears the
  # mismatch as run-stop does without it.
  local N="$day-alpha-53"
  mkstuck $N 53 >/dev/null
  sleep 60 &
  local reused=$!
  python3 - "$S" "$runs/$N" "$reused" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
s = R.read_status(sys.argv[2]); s["turn_pid"] = int(sys.argv[3]); R.write_status(sys.argv[2], s)
PY
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-stop RUN=$N ARGS=--kill 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "run-stop --kill on a mismatch with a reused PID exits 0, stopped" "0 stopped" \
    "$rc $(run_field "$runs/$N" state)"
  assert_grep "...says no process was touched" 'no process was touched' <(printf '%s\n' "$out")
  assert_succeeds "...and leaves the process with the reused PID alive" kill -0 "$reused"
  kill "$reused" 2>/dev/null; wait "$reused" 2>/dev/null
  rmdir "$SANDBOX/end-wt-53"

  # --- runs-clean: ended folders past retention only; lists unless --yes ---
  (cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$R2 >/dev/null 2>&1)
  python3 - "$runs/$R2/status.json" <<'PY'
import json, sys, datetime
d = json.load(open(sys.argv[1]))
d["ended_at"] = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=40)).replace(microsecond=0).isoformat()
open(sys.argv[1], "w").write(json.dumps(d, indent=2))
PY
  local F="$day-alpha-99"; mkdir -p "$runs/$F"; printf 'not json\n' > "$runs/$F/status.json"
  out=$(cd "$ws" && make runs-clean 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make runs-clean (no --yes) exits 0" "0" "$rc"
  assert_grep "...uses the default retention, 30 days" 'retention: 30 day\(s\) \(default\); listing only' <(printf '%s\n' "$out")
  assert_grep "...lists the run that ended 40 days ago" "would delete +$R2 " <(printf '%s\n' "$out")
  assert_no_grep "...not the one that ended today" "would delete +$R1 " <(printf '%s\n' "$out")
  assert_grep "...reports an unreadable record as kept" "keep +$F +\(unreadable" <(printf '%s\n' "$out")
  assert_file "...and deletes nothing" "$runs/$R2/status.json"
  out=$(cd "$ws" && make runs-clean ARGS=--yes 2>&1); rc=$?
  assert_eq "make runs-clean ARGS=--yes exits 0" "0" "$rc"
  assert_no_file "...deletes the old ended run's folder" "$runs/$R2"
  assert_file "...keeps the run that ended today" "$runs/$R1/status.json"
  assert_file "...keeps an open run" "$runs/$R3/status.json"
  assert_file "...and never deletes an unreadable record" "$runs/$F/status.json"
  out=$(cd "$ws" && make runs-clean ARGS="--days 0" 2>&1)
  assert_grep "--days 0 lists every ended run" "would delete +$R1 " <(printf '%s\n' "$out")
  assert_no_grep "...but never an open one" "would delete +$R3 " <(printf '%s\n' "$out")
  assert_fails "runs-clean refuses a negative --days" sh -c "cd '$ws' && make runs-clean ARGS='--days -1'"
  rm -f "${runs:?}/${F:?}/status.json"; rmdir "${runs:?}/${F:?}"
  assert_empty "end, stop and clean leave no temporary file" "$(find "$runs" -name '.*.tmp')"
  assert_empty "...and the wrapper's git status is clean" "$(git -C "$ws" status --porcelain)"

  # The retention comes from config.yml when it sets run_retention_days.
  printf 'run_retention_days: 0\n' >> "$ws/.workspace/config.yml"
  out=$(cd "$ws" && make runs-clean 2>&1)
  assert_grep "run_retention_days in config.yml sets the retention" 'retention: 0 day\(s\) \(config.yml\)' <(printf '%s\n' "$out")
  git -C "$ws" checkout -q -- .workspace/config.yml
  printf 'run_retention_days: soon\n' >> "$ws/.workspace/config.yml"
  assert_fails "...and a value that is not a number of days is refused" sh -c "cd '$ws' && make runs-clean"
  git -C "$ws" checkout -q -- .workspace/config.yml
}

# ---------------------------------------------------------------------------
# 8y. On-main runs and the merge on request (dispatch 013, decisions 25-27)
#
# start-work.py makes a work/<task> branch in its own worktree by default
# (decision 27); --branch is an unknown flag (removed in 011). --main opts in to the
# repo's main checkout: no worktree, no local-list entry, at most one open
# on-main run per repo, and only from a clean main checkout on its default
# branch.
# run-end on an on-main run removes nothing. run-merge.py fast-forwards the
# main checkout to a finished branch run's branch, refuses everything else,
# and never pushes. `claude` is the 8w STUB.
# ---------------------------------------------------------------------------
test_on_main_and_merge() {
  section "8y. On-main runs and the merge on request (dispatch 013)"
  local ws; ws=$(new_ws ws-onmain)
  local S="$ws/.workspace/scripts" runs="$ws/.workspace/runs"
  local bare="$SANDBOX/origin-onmain.git"
  bare_origin "$bare"
  python3 "$S/add-repo.py" "$bare" --name alpha >/dev/null 2>&1
  git -C "$ws/alpha" add -A
  git -C "$ws/alpha" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
    commit -qm "docs(claude): commit-discipline kernel"
  git -C "$ws/alpha" push -q origin main
  git -C "$ws" add -A
  allow_open_runs "$ws" 20
  git -C "$ws" add -A
  git -C "$ws" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "workspace: add alpha"
  local origin0; origin0=$(git -C "$bare" for-each-ref --format='%(refname) %(objectname)')

  local stub="$SANDBOX/onmain-stub-bin"; write_dispatch_stub "$stub"
  local log="$SANDBOX/onmain-stub.log" gate="$SANDBOX/onmain-stub.gate"
  rm -f "$log" "$gate"
  local done_reply; done_reply=$(printf 'Done.\n\n### Child report\n- **Status:** done')
  local day; day=$(python3 -c 'import datetime; print(datetime.date.today().isoformat())')
  local A="$ws/alpha" Ap; Ap=$(cd "$ws/alpha" && pwd -P)
  local out rc h0

  # sw <args...> — start-work with the stub on PATH; output to stdout.
  sw() { (cd "$ws" && env PATH="$stub:$PATH" STUB_LOG="$log" STUB_REPLY="$done_reply" \
            ${SW_ENV:-} python3 "$S/start-work.py" "$@" 2>&1); }
  commit_in() { # commit_in <dir> <file> — one commit by the test author
    printf '%s\n' "$2" > "$1/$2"
    git -C "$1" add "$2"
    git -C "$1" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "feat(x): add $2"
  }

  # --- --main runs in the main checkout: no worktree, no local entry ---
  out=$(SW_ENV="STUB_GATE=$gate" sw alpha 61 --main --title "On main" --prompt "go 61"); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  local M1="$runs/$day-alpha-61"
  assert_eq "start-work --main exits 0" "0" "$rc"
  assert_grep "...and says it runs on main, with no worktree" 'main checkout .*no worktree' \
    <(printf '%s\n' "$out")
  assert_no_file "...makes no worktree folder" "$ws/alpha-work-61"
  assert_eq "...adds no local-list entry" "[]" \
    "$(cd "$S" && python3 -c 'import _runs_lib as R; print(R.read_worktrees())')"
  assert_eq "...makes no branch" "" "$(git -C "$A" branch --list 'work/*')"
  assert_eq "the record says mode main, the main checkout and its default branch" \
    "6 main $Ap main" \
    "$(echo $(run_field "$M1" schema) $(run_field "$M1" mode) $(run_field "$M1" worktree) $(run_field "$M1" branch))"
  local listed; listed=$(python3 "$S/parent-instructions.py" list "$A")
  assert_eq "settings.json lists the parent files of the main checkout" "claudeMdExcludes permissions
$listed" \
    "$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(" ".join(sorted(d))); print("\n".join(d["claudeMdExcludes"]))' "$M1/settings.json" 2>&1)"
  wait_for 10 run_has_pid "$M1"
  assert_eq "...and claude runs in the main checkout" "$Ap" \
    "$(python3 -c 'import json, sys; print(json.loads(open(sys.argv[1]).readline())["cwd"])' "$log")"
  assert_no_grep "...never with bypassPermissions" 'bypassPermissions' "$log"
  assert_empty "the launch changes no tracked wrapper file" "$(git -C "$ws" status --porcelain)"
  assert_empty "...and leaves the main checkout clean" "$(git -C "$A" status --porcelain)"

  # --- at most one open on-main run per repo ---
  local L="$runs/worktrees.json"
  out=$(sw alpha 62 --main --title T --prompt p); rc=$?
  if [ "$rc" -ne 0 ]; then ok "a second on-main run of the same repo is refused"; else bad "a second on-main run of the same repo is refused" "$out"; fi
  assert_grep "...naming the open run" "$day-alpha-61 is an open on-main run of alpha" <(printf '%s\n' "$out")
  assert_no_file "...and nothing is made" "$runs/$day-alpha-62"
  # It is refused while the first run waits for a reply, too: open, not running.
  touch "$gate"; wait_for 10 run_not_running "$M1"; rm -f "$gate"
  assert_fails "...and while the first run is finished but not ended" \
    sh -c "cd '$ws' && PATH='$stub:$PATH' python3 '$S/start-work.py' alpha 62 --main --title T --prompt p"
  assert_no_file "...still nothing made" "$runs/$day-alpha-62"

  # A branch run of the same repo may run beside it: its own worktree.
  # Branch mode is the default (decision 27): no flag.
  out=$(sw alpha 63 --title "Beside" --prompt p); rc=$?
  assert_eq "a branch run (no flag) starts while the on-main run is open" "0" "$rc"
  assert_file "...in its own worktree" "$ws/alpha-work-63/.git"
  wait_for 10 run_not_running "$runs/$day-alpha-63"
  assert_eq "...recorded as mode branch" "branch work/63" \
    "$(echo $(run_field "$runs/$day-alpha-63" mode) $(run_field "$runs/$day-alpha-63" branch))"
  assert_fails "--base with --main is refused" \
    sh -c "cd '$ws' && PATH='$stub:$PATH' python3 '$S/start-work.py' alpha 64 --main --title T --prompt p --base main"
  # The --branch alias is gone (013 follow-up, 011 part 1): an unknown flag.
  out=$(sw alpha 64 --branch --title T --prompt p); rc=$?
  assert_eq "--branch is an unknown flag now (argparse usage error, exit 2)" "2" "$rc"
  assert_grep "...named as unrecognized" 'unrecognized arguments: --branch' <(printf '%s\n' "$out")
  assert_fails "...also with --main" \
    sh -c "cd '$ws' && PATH='$stub:$PATH' python3 '$S/start-work.py' alpha 64 --main --branch --title T --prompt p"
  assert_no_file "...and none of these makes a run" "$runs/$day-alpha-64"
  assert_no_file "...or a worktree" "$ws/alpha-work-64"

  # --- run-end on an on-main run: ended, nothing removed ---
  local head_a; head_a=$(git -C "$A" rev-parse HEAD)
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$day-alpha-61 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make run-end on an on-main run exits 0" "0" "$rc"
  assert_grep "...and says nothing was removed" 'ran on main: no worktree to remove' <(printf '%s\n' "$out")
  assert_eq "...the record keeps its state and gets ended_at" "finished True" \
    "$(run_field "$M1" state) $([ "$(run_field "$M1" ended_at)" != None ] && echo True || echo False)"
  assert_file "...the main checkout is still there" "$A/.git"
  assert_eq "...on the same commit, still clean" "$head_a" "$(git -C "$A" rev-parse HEAD)"
  assert_empty "...with nothing changed in it" "$(git -C "$A" status --porcelain)"
  assert_grep "...and the branch run's entry is untouched" '"name": "alpha-work-63"' "$L"
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-status RUN=$day-alpha-61 2>&1)
  assert_grep "make run-status says it ran on main" '^ended: yes, at .* It ran on main; nothing was removed\.$' <(printf '%s\n' "$out")

  # --- the main checkout must be clean and on its default branch ---
  printf 'scratch\n' > "$A/scratch.txt"
  out=$(sw alpha 65 --main --title T --prompt p); rc=$?
  if [ "$rc" -ne 0 ]; then ok "an on-main start with a dirty main checkout is refused"; else bad "an on-main start with a dirty main checkout is refused" "$out"; fi
  assert_grep "...and says dirty" 'is dirty' <(printf '%s\n' "$out")
  assert_no_file "...nothing made" "$runs/$day-alpha-65"
  rm -f "$A/scratch.txt"
  git -C "$A" checkout -q -b side
  out=$(sw alpha 65 --main --title T --prompt p); rc=$?
  if [ "$rc" -ne 0 ]; then ok "an on-main start off the default branch is refused"; else bad "an on-main start off the default branch is refused" "$out"; fi
  assert_grep "...and names the branch it is on" "on 'side', not on its default branch 'main'" <(printf '%s\n' "$out")
  assert_no_file "...nothing made" "$runs/$day-alpha-65"
  git -C "$A" checkout -q main; git -C "$A" branch -q -D side

  # An unreadable record that may be an on-main run of the repo is refused.
  mkdir -p "$runs/$day-alpha-zz"; printf 'not json\n' > "$runs/$day-alpha-zz/status.json"
  out=$(sw alpha 65 --main --title T --prompt p); rc=$?
  if [ "$rc" -ne 0 ]; then ok "an unreadable run folder of the repo blocks an on-main start"; else bad "an unreadable run folder of the repo blocks an on-main start" "$out"; fi
  rm -rf "${runs:?}/$day-alpha-zz"

  # Once the first on-main run ended, a new one may start.
  out=$(sw alpha 65 --main --title "Second on main" --prompt p); rc=$?
  assert_eq "after run-end, a new on-main run of the repo starts" "0" "$rc"
  wait_for 10 run_not_running "$runs/$day-alpha-65"

  # --- run-merge: refusals ---
  local B63="$day-alpha-63" WT="$ws/alpha-work-63"
  # merge_refused <label> <run> <pattern> — exit non-zero, the reason, main unchanged.
  merge_refused() {
    local main0; main0=$(git -C "$A" rev-parse main)
    out=$(cd "$ws" && PATH="$stub:$PATH" make run-merge RUN="$2" 2>&1); rc=$?
    if [ "$rc" -ne 0 ]; then ok "$1"; else bad "$1" "$out"; fi
    assert_grep "...says why" "$3" <(printf '%s\n' "$out")
    assert_eq "...and main is unchanged" "$main0" "$(git -C "$A" rev-parse main)"
  }
  merge_refused "run-merge refuses an on-main run" "$day-alpha-65" 'ran on main'
  assert_fails "run-merge refuses no RUN" sh -c "cd '$ws' && make run-merge"
  assert_fails "run-merge refuses an unknown run" sh -c "cd '$ws' && make run-merge RUN=2026-01-01-alpha-zz"
  # A branch run that is not finished: the child did not report done.
  out=$(cd "$ws" && env PATH="$stub:$PATH" STUB_REPLY="A question?" \
          python3 "$S/start-work.py" alpha 66 --title T --prompt p 2>&1)
  wait_for 10 run_not_running "$runs/$day-alpha-66"
  commit_in "$ws/alpha-work-66" w66.txt
  merge_refused "run-merge refuses a waiting run" "$day-alpha-66" 'is waiting, not finished'
  # A running branch run.
  out=$(cd "$ws" && env PATH="$stub:$PATH" STUB_GATE="$gate" STUB_REPLY="$done_reply" \
          python3 "$S/start-work.py" alpha 67 --title T --prompt p 2>&1)
  wait_for 10 run_has_pid "$runs/$day-alpha-67"
  merge_refused "run-merge refuses a running run" "$day-alpha-67" 'is running'
  touch "$gate"; wait_for 10 run_not_running "$runs/$day-alpha-67"; rm -f "$gate"

  commit_in "$WT" w63.txt
  printf 'scratch\n' > "$WT/scratch.txt"
  merge_refused "run-merge refuses a dirty worktree" "$B63" "worktree .* is dirty"
  rm -f "$WT/scratch.txt"
  printf 'scratch\n' > "$A/scratch.txt"
  merge_refused "run-merge refuses a dirty main checkout" "$B63" "alpha is dirty"
  rm -f "$A/scratch.txt"
  git -C "$A" checkout -q -b side
  merge_refused "run-merge refuses a main checkout off its default branch" "$B63" "not on its default branch 'main'"
  git -C "$A" checkout -q main; git -C "$A" branch -q -D side

  # An on-main run of the repo is running: its child works in the checkout.
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$day-alpha-65 2>&1)
  out=$(SW_ENV="STUB_GATE=$gate" sw alpha 68 --main --title T --prompt p)
  wait_for 10 run_has_pid "$runs/$day-alpha-68"
  merge_refused "run-merge refuses while an on-main run of the repo is running" "$B63" "on-main run .*-alpha-68 of alpha is running"
  touch "$gate"; wait_for 10 run_not_running "$runs/$day-alpha-68"; rm -f "$gate"

  # --- run-merge: a fast-forward ---
  local tip; tip=$(git -C "$WT" rev-parse HEAD)
  h0=$(file_hash "$runs/$B63/status.json")
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-merge RUN=$B63 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make run-merge on a finished branch run exits 0" "0" "$rc"
  assert_eq "...main is fast-forwarded to the run branch" "$tip" "$(git -C "$A" rev-parse main)"
  assert_eq "...with no merge commit: main's tip is the branch's own commit" "$tip $tip" \
    "$(git -C "$A" rev-parse main) $(git -C "$A" rev-parse work/63)"
  assert_file "...the work is in the main checkout" "$A/w63.txt"
  assert_grep "...and it says it did not push" 'not pushed' <(printf '%s\n' "$out")
  assert_eq "...the run is not ended, the record unchanged" "$h0" "$(file_hash "$runs/$B63/status.json")"
  assert_file "...the worktree stays until run-end" "$WT/.git"
  out=$(cd "$ws" && PATH="$stub:$PATH" make run-end RUN=$B63 2>&1); rc=$?
  assert_eq "run-end after the merge removes the worktree" "0 False" \
    "$rc $([ -e "$WT" ] && echo True || echo False)"

  # Not a fast-forward: main moved on after the branch started.
  out=$(cd "$ws" && env PATH="$stub:$PATH" STUB_REPLY="$done_reply" \
          python3 "$S/start-work.py" alpha 69 --title T --prompt p 2>&1)
  wait_for 10 run_not_running "$runs/$day-alpha-69"
  commit_in "$ws/alpha-work-69" w69.txt
  commit_in "$A" main-only.txt
  local b69; b69=$(git -C "$A" rev-parse work/69)
  merge_refused "run-merge refuses a merge that is not a fast-forward" "$day-alpha-69" 'not a fast-forward'
  assert_eq "...and does not rebase the run branch" "$b69" "$(git -C "$A" rev-parse work/69)"
  assert_fails "...or bring its work into main" git -C "$A" merge-base --is-ancestor "$b69" main
  assert_empty "...and leaves the main checkout clean" "$(git -C "$A" status --porcelain)"

  # --- no command pushed ---
  assert_eq "no verb pushed: the origin's refs are as they were" "$origin0" \
    "$(git -C "$bare" for-each-ref --format='%(refname) %(objectname)')"
  assert_empty "...and the wrapper's git status is clean" "$(git -C "$ws" status --porcelain)"
  assert_empty "...and no temporary file is left" "$(find "$runs" -name '.*.tmp')"
}

# ---------------------------------------------------------------------------
# 8z. The watch view (dispatch 011, decision 21)
#
# `make runs ARGS=--watch` redraws `read_runs()` every N seconds: one line per
# open run with repo, task, title, state, mode, turn, age, tokens and an age
# flag. Fixture records only; `claude` is the 8w STUB with an empty live view.
# The token count reads transcripts under $CLAUDE_CONFIG_DIR/projects, here a
# sandbox folder, never ~/.claude.
# ---------------------------------------------------------------------------
test_watch_view() {
  section "8z. The watch view (dispatch 011)"
  local ws; ws=$(new_ws ws-watch)
  local S="$ws/.workspace/scripts" runs="$ws/.workspace/runs"
  local stub="$SANDBOX/watch-stub-bin"; write_dispatch_stub "$stub"
  local cfgdir="$SANDBOX/watch-claude"; rm -rf "$cfgdir"
  local agents="$SANDBOX/watch-agents.json"; printf '[]\n' > "$agents"
  local out rc

  # mkw <id> <task> <state> <minutes-old> <mode> [ended] — one fixture record;
  # prints its session ID.
  mkw() {
    mkdir -p "$runs/$1"
    python3 - "$S" "$runs/$1" "$@" <<'PY'
import sys, uuid; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
from datetime import datetime, timedelta, timezone
rdir, _id, task, state, mins, mode = sys.argv[2:8]
ended = len(sys.argv) > 8
when = (datetime.now(timezone.utc) - timedelta(minutes=int(mins))).isoformat(timespec="seconds")
sid = str(uuid.uuid4())
s = R.new_status(repo="kid", task=task, title=f"Watch task {task}", worktree="/nowhere",
                 branch="main" if mode == "main" else f"work/{task}", session_id=sid)
s.update(state=state, pid=None, exit_code=None if state == "running" else 0,
         result_file=None if state == "running" else "turns/1.json", mode=mode,
         updated_at=when, ended_at=when if ended else None)
R.write_status(rdir, s)
# write_status stamps updated_at with now: set the fixture age after it.
import json, os
f = os.path.join(rdir, R.STATUS_FILE); d = json.load(open(f)); d["updated_at"] = when
open(f, "w").write(json.dumps(d))
print(sid)
PY
  }
  local Wold=2026-11-20-kid-wold Wnew=2026-11-21-kid-wnew Fnew=2026-11-22-kid-fnew
  local Fold=2026-11-23-kid-fold Stp=2026-11-24-kid-stp Run=2026-11-25-kid-run
  local End=2026-11-26-kid-end
  local sWold sFnew sRun
  sWold=$(mkw $Wold wold waiting 120 branch)
  mkw $Wnew wnew waiting 5 branch >/dev/null
  sFnew=$(mkw $Fnew fnew finished 10 main)
  mkw $Fold fold finished 2880 branch >/dev/null
  mkw $Stp stp stopped 30 branch >/dev/null
  sRun=$(mkw $Run run running 90 branch)      # no PID, old: the reader's MISMATCH
  mkw $End end finished 5 branch ended >/dev/null

  # Transcripts. Fnew: one response written as two records (same message.id,
  # same usage), one more response, a half-written last line, and a
  # subagent file. Counted once each: in = (10+100+1000) + (5+0+2000) +
  # sub (1+2+3) = 3121; out = 50 + 7 + 4 = 61. The running run has a
  # transcript too, but a running run shows no count.
  local proj="$cfgdir/projects/-some-encoded-path"
  mkdir -p "$proj/$sFnew/subagents"
  {
    printf '{"type":"user","message":{"role":"user","content":"go"}}\n'
    printf '{"type":"assistant","requestId":"r1","message":{"id":"msg_1","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":50}}}\n'
    printf '{"type":"assistant","requestId":"r1","message":{"id":"msg_1","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":50}}}\n'
    printf '{"type":"assistant","requestId":"r2","message":{"id":"msg_2","usage":{"input_tokens":5,"cache_read_input_tokens":2000,"output_tokens":7}}}\n'
    printf '{"type":"assistant","message":{"id":"msg_3","usa'
  } > "$proj/$sFnew.jsonl"
  printf '{"type":"assistant","isSidechain":true,"message":{"id":"msg_s","usage":{"input_tokens":1,"cache_creation_input_tokens":2,"cache_read_input_tokens":3,"output_tokens":4}}}\n' \
    > "$proj/$sFnew/subagents/agent-a1.jsonl"
  printf '{"type":"assistant","message":{"id":"m","usage":{"input_tokens":9,"output_tokens":9}}}\n' \
    > "$proj/$sRun.jsonl"
  assert_eq "the token sum counts each message.id once, subagents included" \
    "3121 61 2" \
    "$(cd "$S" && CLAUDE_CONFIG_DIR="$cfgdir" python3 -c '
import sys, _runs_lib as R, _runs_tokens as T
t = T.run_tokens(R.read_status(sys.argv[1])); print(t["in"], t["out"], t["files"])' "$runs/$Fnew" 2>&1)"
  assert_eq "...and a run with no transcript has no count" "None -" \
    "$(cd "$S" && CLAUDE_CONFIG_DIR="$cfgdir" python3 -c '
import sys, _runs_lib as R, _runs_tokens as T
t = T.run_tokens(R.read_status(sys.argv[1])); print(t, T.format_tokens(t))' "$runs/$Wold" 2>&1)"

  # --- one redraw, color off, then stop ---
  local hashes; hashes=$(cat "$runs"/*/status.json | file_hash /dev/stdin)
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" CLAUDE_CONFIG_DIR="$cfgdir" \
          NO_COLOR=1 make runs ARGS="--watch --count 1" 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make runs ARGS='--watch --count 1' draws one frame and exits 0" "0" "$rc"
  assert_eq "...exactly one frame" "1" "$(printf '%s\n' "$out" | grep -c '^runs · every ')"
  assert_grep "the header names the config defaults: 10s, 60m, 120m" \
    '^runs · every 10s · .* · Ctrl-C stops · age limit 60m, new finished < 120m$' <(printf '%s\n' "$out")
  assert_grep "it lists the columns" '^REPO +TASK +TITLE +STATE +MODE +TURN +AGE +TOKENS +FLAG$' <(printf '%s\n' "$out")
  assert_grep "an old waiting run is flagged over the age limit" '^kid +wold +Watch task wold +waiting +branch +1 +2h +- +over 60m$' <(printf '%s\n' "$out")
  assert_grep "a recent waiting run is not flagged" '^kid +wnew .* waiting +branch +1 +5m +-$' <(printf '%s\n' "$out")
  assert_grep "a recent finished run is new, on main, with its token count" '^kid +fnew .* finished +main +1 +10m +3.1k/61 +new$' <(printf '%s\n' "$out")
  assert_grep "an old finished run has no flag (it is only dimmed)" '^kid +fold .* finished +branch +1 +2d +-$' <(printf '%s\n' "$out")
  assert_grep "a stopped run has no flag" '^kid +stp .* stopped +branch +1 +30m +-$' <(printf '%s\n' "$out")
  assert_grep "a running run with no live process is a MISMATCH, with no token count" '^kid +run .* running +branch +1 +1h +- +MISMATCH$' <(printf '%s\n' "$out")
  assert_no_grep "an ended run is not listed" '^kid +end ' <(printf '%s\n' "$out")
  assert_grep "...it is counted" '^1 ended run\(s\) hidden$' <(printf '%s\n' "$out")
  assert_no_grep "no escape code with NO_COLOR, nor on a pipe" $'\033' <(printf '%s\n' "$out")
  assert_eq "the watch view rewrites no status.json" "$hashes" "$(cat "$runs"/*/status.json | file_hash /dev/stdin)"

  # --- color, only on a terminal and only without NO_COLOR ---
  assert_eq "color: red over the limit, bold new, dim old; plain rows stay plain" \
    "red bold dim plain" \
    "$(cd "$S" && CLAUDE_CONFIG_DIR="$cfgdir" python3 -c '
import runs, _runs_reader as RR
s = {"run_watch_interval_seconds": 10, "run_age_limit_minutes": 60, "run_recent_minutes": 120}
text = runs.render_watch(RR.read_runs(live=False), s, color=True)
def style(task):
    line = next(l for l in text.splitlines() if " " + task + " " in l)
    return {"\033[31;1m": "red", "\033[1m": "bold", "\033[2m": "dim"}.get(line[:line.find("m") + 1] if line.startswith("\033") else "", "plain")
print(style("wold"), style("fnew"), style("fold"), style("wnew"))' 2>&1)"
  assert_eq "color is on for a terminal, off with NO_COLOR or off a terminal" "True False False" \
    "$(cd "$S" && python3 -c '
import os, runs
class Tty:
    def isatty(self): return True
class Pipe:
    def isatty(self): return False
os.environ.pop("NO_COLOR", None); a = runs.use_color(Tty()); b = runs.use_color(Pipe())
os.environ["NO_COLOR"] = "1"; print(a, runs.use_color(Tty()), b)' 2>&1)"

  # --- config.yml sets the limits; --interval overrides the interval ---
  cp "$ws/.workspace/config.yml" "$SANDBOX/watch-config.bak"
  printf 'run_watch_interval_seconds: 7\nrun_age_limit_minutes: 180\nrun_recent_minutes: 5\n' >> "$ws/.workspace/config.yml"
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" CLAUDE_CONFIG_DIR="$cfgdir" \
          make runs ARGS="--watch --count 1" 2>&1)
  assert_grep "config.yml sets the interval and both limits" '^runs · every 7s · .* age limit 180m, new finished < 5m$' <(printf '%s\n' "$out")
  assert_grep "...a 2h waiting run is under a 180m limit" '^kid +wold .* waiting +branch +1 +2h +-$' <(printf '%s\n' "$out")
  assert_grep "...a 10m finished run is not new under a 5m window" '^kid +fnew .* finished +main +1 +10m +3.1k/61$' <(printf '%s\n' "$out")
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" make runs ARGS="--watch --count 1 --interval 3" 2>&1)
  assert_grep "--interval overrides config.yml" '^runs · every 3s · ' <(printf '%s\n' "$out")
  printf 'run_age_limit_minutes: 0\n' >> "$ws/.workspace/config.yml"
  out=$(cd "$ws" && PATH="$stub:$PATH" make runs ARGS="--watch --count 1" 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then ok "a bad config value is refused"; else bad "a bad config value is refused" "$out"; fi
  assert_grep "...naming the key" 'run_age_limit_minutes in config.yml must be a whole number, 1 or more; got 0' <(printf '%s\n' "$out")
  cp "$SANDBOX/watch-config.bak" "$ws/.workspace/config.yml"

  # --- flag misuse ---
  assert_fails "--watch with --json is refused" python3 "$S/runs.py" list --watch --json --count 1
  assert_fails "--count without --watch is refused" python3 "$S/runs.py" list --count 1
  assert_fails "--interval 0 is refused" python3 "$S/runs.py" list --watch --interval 0 --count 1

  # --- Ctrl-C stops it cleanly: SIGINT to the process group, as a terminal sends ---
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_AGENTS="$agents" python3 - "$S/runs.py" <<'PY'
import os, signal, subprocess, sys, time
p = subprocess.Popen([sys.executable, sys.argv[1], "list", "--watch", "--interval", "1"],
                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                     start_new_session=True)
time.sleep(2.5)
os.killpg(p.pid, signal.SIGINT)
out, _ = p.communicate(timeout=15)
print(f"rc={p.returncode} frames={out.count('runs · every ')} "
      f"stopped={'watch stopped' in out} traceback={'Traceback' in out}")
PY
)
  assert_grep "Ctrl-C: exit 0 after more than one redraw, 'watch stopped', no traceback" \
    '^rc=0 frames=([2-9]|[1-9][0-9]) stopped=True traceback=False$' <(printf '%s\n' "$out")
  assert_empty "the watch view leaves the wrapper clean" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 8z2. A turn starts without the leader's make variables (dispatch 013;
# decision 30, open question 13)
#
# `make` exports MAKEFLAGS, MAKELEVEL, MFLAGS, MAKEOVERRIDES and each
# command-line variable (ARGS, RUN, FILE) to its recipe. A turn started by
# `make start-work` or `make run-reply` must not pass them on to claude, or
# every `make` the child runs gets the leader's ARGS. The stub claude writes
# its environment to a file per turn. A variable set by the caller outside
# make (ENV_KEEP) must still arrive: nothing else is removed.
# ---------------------------------------------------------------------------
write_env_stub() { # write_env_stub <dir>
  mkdir -p "$1"
  cat > "$1/claude" <<'PY'
#!/usr/bin/env python3
# Stub claude: logs its environment, then asks a question (turn 1) or ends.
import json, os, sys
args = sys.argv[1:]
if args[:1] == ["agents"]:
    print("[]"); sys.exit(0)
resume = "-r" in args
sid = args[args.index("-r" if resume else "--session-id") + 1]
with open(os.path.join(os.environ["STUB_ENV_DIR"], "turn-2.json" if resume else "turn-1.json"), "w") as f:
    json.dump(dict(os.environ), f)
status = "done" if resume else "needs-decision"
print(json.dumps({"type": "result", "is_error": False, "session_id": sid,
                  "result": f"ok\n\n### Child report\n- **Status:** {status}"}))
PY
  chmod +x "$1/claude"
}

test_turn_env() {
  section "8z2. A turn starts without the leader's make variables (dispatch 013, decision 30)"
  local ws; ws=$(new_ws ws-env)
  local bare="$SANDBOX/origin-env.git"
  bare_origin "$bare"
  python3 "$ws/.workspace/scripts/add-repo.py" "$bare" --name alpha >/dev/null 2>&1
  git -C "$ws/alpha" add -A
  git -C "$ws/alpha" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
    commit -qm "docs(claude): commit-discipline kernel"
  git -C "$ws/alpha" push -q origin main
  git -C "$ws" add -A
  git -C "$ws" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "workspace: add alpha"

  local stub="$SANDBOX/env-stub-bin"; write_env_stub "$stub"
  local envdir="$SANDBOX/env-log"; rm -rf "$envdir"; mkdir -p "$envdir"
  local day; day=$(python3 -c 'import datetime; print(datetime.date.today().isoformat())')
  local rid="$day-alpha-77" rd="$ws/.workspace/runs/$day-alpha-77"
  local brief="$SANDBOX/brief-77.md" reply="$SANDBOX/reply-77.md"
  printf '# Brief\n\nWork on task 77.\n' > "$brief"
  printf 'Use one hour.\n' > "$reply"
  local out rc

  # leaked <env-json> — the make variables found in one turn's environment.
  leaked() {
    python3 - "$1" <<'PY'
import json, sys
env = json.load(open(sys.argv[1]))
names = ("MAKEFLAGS", "MAKELEVEL", "MFLAGS", "MAKEOVERRIDES", "ARGS", "RUN", "FILE")
print(" ".join(n for n in names if n in env) or "none")
PY
  }
  env_field() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], "<unset>"))' "$1" "$2"; }

  # --- turn 1 through make start-work, with RUN and FILE on the command line too ---
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_ENV_DIR="$envdir" ENV_KEEP=kept \
        make start-work ARGS="alpha 77 --title 'Env check' --prompt-file $brief" RUN=leak FILE=leak 2>&1); rc=$?
  assert_eq "make start-work exits 0" "0" "$rc"
  if wait_for 10 run_not_running "$rd"; then ok "turn 1 ends"; else bad "turn 1 ends" "$(run_field "$rd" state)"; fi
  assert_eq "...waiting, so a reply can follow" "waiting" "$(run_field "$rd" state)"
  assert_eq "turn 1 (make start-work): no make variable reaches claude" "none" "$(leaked "$envdir/turn-1.json")"
  assert_eq "...and the caller's own variables still do" "kept" "$(env_field "$envdir/turn-1.json" ENV_KEEP)"
  # The stub folder is one PATH entry, not always the first: under a pyenv shim,
  # `pyenv exec` puts the Python version's bin folder in front of the PATH.
  assert_eq "...PATH included" "$stub" \
    "$(env_field "$envdir/turn-1.json" PATH | tr : '\n' | grep -Fx -- "$stub")"

  # --- turn 2 through make run-reply, with ARGS on the command line too ---
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_ENV_DIR="$envdir" ENV_KEEP=kept \
        make run-reply RUN="$rid" FILE="$reply" ARGS=leak 2>&1); rc=$?
  assert_eq "make run-reply exits 0" "0" "$rc"
  if wait_for 10 run_not_running "$rd"; then ok "turn 2 ends"; else bad "turn 2 ends" "$(run_field "$rd" state)"; fi
  assert_eq "turn 2 (make run-reply): no make variable reaches claude" "none" "$(leaked "$envdir/turn-2.json")"
  assert_eq "...and the caller's own variables still do" "kept" "$(env_field "$envdir/turn-2.json" ENV_KEEP)"

  # --- the unit: turn_env drops exactly the seven names ---
  out=$(python3 - "$ws/.workspace/scripts" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
src = {n: "x" for n in R.MAKE_ENV_VARS}; src.update(HOME="/h", MAKE="make", OTHER="1")
print(sorted(R.turn_env(src)))
PY
)
  assert_eq "turn_env removes only the make variables" "['HOME', 'MAKE', 'OTHER']" "$out"
  assert_empty "the runs leave the wrapper clean" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 8z4. The limit on open runs (dispatch 010, decision 33)
#
# start-work.py refuses, before it makes anything, when run_max_open runs
# (config.yml, default 2) are open across all repos. A run is open until
# run-end sets ended_at, in any state. The refusal lists the open runs and
# names `make run-end`. No queue, no override flag. `claude` is the 8w STUB.
# ---------------------------------------------------------------------------
test_open_limit() {
  section "8z4. The limit on open runs (dispatch 010)"
  local ws; ws=$(new_ws ws-limit)
  local S="$ws/.workspace/scripts" runs="$ws/.workspace/runs"
  local repo
  for repo in alpha beta; do
    bare_origin "$SANDBOX/origin-limit-$repo.git"
    python3 "$S/add-repo.py" "$SANDBOX/origin-limit-$repo.git" --name "$repo" >/dev/null 2>&1
    git -C "$ws/$repo" add -A
    git -C "$ws/$repo" -c user.email="$TEST_AUTHOR" -c user.name=Dev \
      commit -qm "docs(claude): commit-discipline kernel"
  done
  git -C "$ws" add -A
  git -C "$ws" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "workspace: add alpha, beta"

  local stub="$SANDBOX/limit-stub-bin"; write_dispatch_stub "$stub"
  local done_reply; done_reply=$(printf 'Done.\n\n### Child report\n- **Status:** done')
  local day; day=$(python3 -c 'import datetime; print(datetime.date.today().isoformat())')
  local out rc
  sw() { (cd "$ws" && env PATH="$stub:$PATH" STUB_REPLY="$done_reply" \
            python3 "$S/start-work.py" "$@" 2>&1); }

  # Two runs in two repos, one per mode. Both finish: finished still counts.
  sw alpha 71 --title "Seventy-one" --prompt go >/dev/null
  sw beta 72 --main --title "Seventy-two" --prompt go >/dev/null
  wait_for 10 run_not_running "$runs/$day-alpha-71"; wait_for 10 run_not_running "$runs/$day-beta-72"
  assert_eq "fixture: two finished runs, not ended" "finished finished" \
    "$(run_field "$runs/$day-alpha-71" state) $(run_field "$runs/$day-beta-72" state)"

  out=$(sw alpha 73 --title "Seventy-three" --prompt go); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  if [ "$rc" -ne 0 ]; then ok "start-work at the default limit (2) exits non-zero"; else bad "start-work at the default limit (2) exits non-zero" "$out"; fi
  assert_grep "...says 2 runs are open and names run_max_open" '2 runs are open, and run_max_open in config.yml is 2' <(printf '%s\n' "$out")
  assert_grep "...lists the open run of one repo with its state" "^  $day-alpha-71  finished$" <(printf '%s\n' "$out")
  assert_grep "...and of the other repo" "^  $day-beta-72  finished$" <(printf '%s\n' "$out")
  assert_grep "...and names make run-end" 'make run-end RUN=<id>' <(printf '%s\n' "$out")
  assert_no_file "...and makes no run folder" "$runs/$day-alpha-73"
  assert_no_file "...no worktree" "$ws/alpha-work-73"
  assert_eq "...and no branch" "" "$(git -C "$ws/alpha" branch --list 'work/73')"
  out=$(sw alpha 73 --main --title "Seventy-three" --prompt go); rc=$?
  if [ "$rc" -ne 0 ]; then ok "an on-main start-work at the limit is refused too"; else bad "an on-main start-work at the limit is refused too" "$out"; fi
  assert_no_file "...and makes no run folder" "$runs/$day-alpha-73"

  # A stopped run that is not ended still counts; an ended one does not.
  (cd "$ws" && PATH="$stub:$PATH" make run-end RUN="$day-beta-72" >/dev/null 2>&1)
  out=$(sw alpha 73 --title "Seventy-three" --prompt go); rc=$?
  assert_eq "after make run-end, start-work takes the free place" "0" "$rc"
  wait_for 10 run_not_running "$runs/$day-alpha-73"
  python3 - "$S" "$runs/$day-alpha-73" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
s = R.read_status(sys.argv[2]); s["state"] = R.STOPPED; R.write_status(sys.argv[2], s)
PY
  out=$(sw beta 74 --title "Seventy-four" --prompt go); rc=$?
  if [ "$rc" -ne 0 ]; then ok "a stopped run that is not ended still counts as open"; else bad "a stopped run that is not ended still counts as open" "$out"; fi
  assert_grep "...and is listed as stopped" "^  $day-alpha-73  stopped$" <(printf '%s\n' "$out")
  assert_no_grep "...the ended run is not listed" "$day-beta-72" <(printf '%s\n' "$out")

  # An unreadable record counts: nothing says it ended.
  mkdir -p "$runs/$day-gamma-1"; printf 'not json\n' > "$runs/$day-gamma-1/status.json"
  printf 'run_max_open: 3\n' >> "$ws/.workspace/config.yml"
  out=$(sw beta 74 --title "Seventy-four" --prompt go); rc=$?
  if [ "$rc" -ne 0 ]; then ok "an unreadable run folder counts as open"; else bad "an unreadable run folder counts as open" "$out"; fi
  assert_grep "...and is listed as unreadable" "^  $day-gamma-1  unreadable$" <(printf '%s\n' "$out")
  assert_grep "...with the limit from config.yml" 'run_max_open in config.yml is 3' <(printf '%s\n' "$out")
  rm -rf "${runs:?}/$day-gamma-1"

  # Two launches at once for the last place: exactly one starts (start_locked).
  out=$( (sw beta 75 --title "Seventy-five" --prompt go >/dev/null; echo "rc75=$?") &
         (sw beta 76 --title "Seventy-six" --prompt go >/dev/null; echo "rc76=$?") & wait)
  local made=0
  [ -d "$runs/$day-beta-75" ] && made=$((made + 1))
  [ -d "$runs/$day-beta-76" ] && made=$((made + 1))
  assert_eq "two launches at once for the last place: exactly one starts" "1" "$made"
  assert_eq "...and exactly one exits 0" "1" "$(printf '%s\n' "$out" | grep -c '=0$')"
  assert_eq "...and only its worktree exists" "1" \
    "$(ls -d "$ws"/beta-work-75 "$ws"/beta-work-76 2>/dev/null | wc -l | tr -d ' ')"

  printf 'run_max_open: two\n' >> "$ws/.workspace/config.yml"
  out=$(sw alpha 77 --title "Seventy-seven" --prompt go); rc=$?
  if [ "$rc" -ne 0 ]; then ok "a run_max_open that is not a whole number is refused"; else bad "a run_max_open that is not a whole number is refused" "$out"; fi
  assert_no_file "...and makes no run folder" "$runs/$day-alpha-77"
  git -C "$ws" checkout -q -- .workspace/config.yml
  local d
  for d in "$runs"/*/; do wait_for 10 run_not_running "${d%/}"; done
}

# ---------------------------------------------------------------------------
# 8z3. The push alert (dispatch 011, decision 29)
#
# `runs-alert.py check` reads the open runs with the reader behind `make runs`
# and posts one notification per change. `osascript` and `launchctl` are
# stubs on PATH, and HOME is a temp folder: the suite loads no real launchd
# job and posts no real notification. A run that is `running` and not a
# MISMATCH needs a live process whose command names claude: a `sleep` with
# argv[0] `claude-alert-stub`.
# ---------------------------------------------------------------------------
write_alert_stubs() { # write_alert_stubs <dir>
  mkdir -p "$1"
  cat > "$1/osascript" <<'PY'
#!/usr/bin/env python3
# Stub osascript: logs the notification's (title, message); STUB_NOTIFY_FAIL fails it.
import json, os, sys
a = sys.argv[1:]
if os.environ.get("STUB_NOTIFY_FAIL"):
    print("execution error: stub", file=sys.stderr); sys.exit(1)
with open(os.environ["STUB_NOTIFY_LOG"], "a") as f:
    f.write(json.dumps({"title": a[-1], "message": a[-2]}) + "\n")
PY
  cat > "$1/launchctl" <<'PY'
#!/usr/bin/env python3
# Stub launchctl: logs argv; a loaded job is a marker file in STUB_LAUNCHD_DIR.
import os, sys
a = sys.argv[1:]
d = os.environ["STUB_LAUNCHD_DIR"]
with open(os.path.join(d, "calls.log"), "a") as f:
    f.write(" ".join(a) + "\n")
def marker(label): return os.path.join(d, label + ".loaded")
if a[0] == "print":
    sys.exit(0 if os.path.exists(marker(a[1].rsplit("/", 1)[1])) else 113)
if a[0] == "bootstrap":
    label = os.path.basename(a[2])[:-len(".plist")]
    if os.path.exists(marker(label)):
        print("Bootstrap failed: 5: Input/output error", file=sys.stderr); sys.exit(5)
    open(marker(label), "w").close(); sys.exit(0)
if a[0] == "bootout":
    m = marker(a[1].rsplit("/", 1)[1])
    if not os.path.exists(m):
        print("Boot-out failed: 3: No such process", file=sys.stderr); sys.exit(3)
    os.unlink(m); sys.exit(0)
sys.exit(64)
PY
  chmod +x "$1/osascript" "$1/launchctl"
}

test_push_alert() {
  section "8z3. The push alert (dispatch 011, decision 29)"
  local ws; ws=$(new_ws ws-alert)
  local S="$ws/.workspace/scripts" runs="$ws/.workspace/runs"
  local stub="$SANDBOX/alert-stub-bin"; write_alert_stubs "$stub"
  local nlog="$SANDBOX/alert-notify.log" ld="$SANDBOX/alert-launchd"
  local home="$SANDBOX/alert-home"
  rm -rf "$nlog" "$ld" "$home"; mkdir -p "$ld" "$home"; : > "$nlog"
  local seen="$runs/.alert-seen.json" out rc

  # A live process whose command names claude, for a `running` run that is
  # not a MISMATCH.
  bash -c 'exec -a claude-alert-stub sleep 600' &
  local live=$!

  # alert_check — one check through make, with the stubs; prints nothing on success.
  alert_check() {
    (cd "$ws" && PATH="$stub:$PATH" STUB_NOTIFY_LOG="$nlog" make runs-alert 2>&1)
  }
  notes() { wc -l < "$nlog" | tr -d ' '; }
  # mka <id> <task> <state> <turn> <minutes-old> [pid] — write a run's record.
  mka() {
    mkdir -p "$runs/$1"
    python3 - "$S" "$runs/$1" "$@" <<'PY'
import json, os, sys, uuid; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
from datetime import datetime, timedelta, timezone
rdir, _id, task, state, turn, mins = sys.argv[2:8]
pid = int(sys.argv[8]) if len(sys.argv) > 8 else None
f = os.path.join(rdir, R.STATUS_FILE)
if not os.path.exists(f):
    R.write_status(rdir, R.new_status(repo="kid", task=task, title=f"Alert task {task}",
                   worktree="/nowhere", branch=f"work/{task}", session_id=str(uuid.uuid4())))
d = json.load(open(f))
d.update(state=state, turn=int(turn), pid=pid,
         exit_code=None if state == "running" else 0,
         result_file=None if state == "running" else f"turns/{turn}.json",
         updated_at=(datetime.now(timezone.utc) - timedelta(minutes=int(mins))).isoformat(timespec="seconds"))
open(f, "w").write(json.dumps(d))
PY
  }
  end_run() { (cd "$S" && python3 -c 'import sys, _runs_lib as R; R.mark_ended(sys.argv[1])' "$runs/$1"); }

  # --- no open run: nothing posted, exit 0 ---
  out=$(alert_check); rc=$?
  assert_eq "no open run: make runs-alert exits 0 and prints nothing" "0:" "$rc:$out"
  assert_eq "...and posts nothing" "0" "$(notes)"

  # --- first check with runs and no last-seen file: records, alerts for nothing ---
  local A=2026-11-20-kid-a B=2026-11-21-kid-b C=2026-11-22-kid-c D=2026-11-23-kid-d E=2026-11-24-kid-e
  mka $A a running 1 1 "$live"
  mka $B b waiting 1 5
  mka $C c finished 1 10
  rm -f "$seen"
  out=$(alert_check); rc=$?
  assert_eq "first check: exit 0, no output" "0:" "$rc:$out"
  assert_eq "...posts nothing (no replay of old results)" "0" "$(notes)"
  assert_eq "...records every open run with state, turn, mismatch and over" \
    "$A running 1 False False|$B waiting 1 False False|$C finished 1 False False" \
    "$(python3 -c 'import json,sys; r=json.load(open(sys.argv[1]))["runs"]
print("|".join(" ".join([k] + [str(v[x]) for x in ("state", "turn", "mismatch", "over")]) for k, v in sorted(r.items())))' "$seen")"
  local hashes
  alert_check >/dev/null
  assert_eq "a check with no change posts nothing" "0" "$(notes)"

  # --- a state change alerts once, and names workspace, repo, title, state ---
  mka $A a waiting 1 0
  alert_check >/dev/null
  assert_eq "running -> waiting posts one notification" "1" "$(notes)"
  assert_eq "...titled workspace, repo, new state; the message names the task title" \
    '{"title": "ws-alert: kid waiting", "message": "Alert task a (task a, turn 1)"}' "$(tail -1 "$nlog")"
  alert_check >/dev/null
  assert_eq "...and not again on the next check" "1" "$(notes)"
  mka $A a running 2 0 "$live"
  alert_check >/dev/null
  assert_eq "a reply (running, turn 2) posts nothing" "1" "$(notes)"
  mka $A a waiting 2 0
  alert_check >/dev/null
  assert_eq "a second waiting, on turn 2, alerts again" "2" "$(notes)"
  mka $C c stopped 1 0
  alert_check >/dev/null
  assert_eq "finished -> stopped alerts" "ws-alert: kid stopped" \
    "$(tail -1 "$nlog" | python3 -c 'import json,sys; print(json.load(sys.stdin)["title"])')"

  # --- the age limit: once per crossing ---
  local n; n=$(notes)
  mka $B b waiting 1 61
  alert_check >/dev/null; alert_check >/dev/null
  assert_eq "a waiting run past the 60m limit alerts once over two checks" "$((n + 1))" "$(notes)"
  assert_eq "...as 'waiting, over 60m'" "ws-alert: kid waiting, over 60m" \
    "$(tail -1 "$nlog" | python3 -c 'import json,sys; print(json.load(sys.stdin)["title"])')"
  mka $B b waiting 1 5;  alert_check >/dev/null
  mka $B b waiting 1 90; alert_check >/dev/null
  assert_eq "...and again after it drops under the limit and crosses it again" "$((n + 2))" "$(notes)"

  # --- a MISMATCH alerts once, and only as MISMATCH ---
  n=$(notes)
  mka $D d running 1 90
  alert_check >/dev/null; alert_check >/dev/null
  assert_eq "a new run that is a MISMATCH alerts once, with no age alert too" "$((n + 1))" "$(notes)"
  assert_eq "...as MISMATCH" "ws-alert: kid MISMATCH" \
    "$(tail -1 "$nlog" | python3 -c 'import json,sys; print(json.load(sys.stdin)["title"])')"
  mka $E e finished 1 0
  alert_check >/dev/null
  assert_eq "a run first seen already finished alerts" "ws-alert: kid finished" \
    "$(tail -1 "$nlog" | python3 -c 'import json,sys; print(json.load(sys.stdin)["title"])')"
  hashes=$(cat "$runs"/*/status.json | file_hash /dev/stdin)
  alert_check >/dev/null
  assert_eq "a check rewrites no status.json" "$hashes" "$(cat "$runs"/*/status.json | file_hash /dev/stdin)"

  # --- ended runs drop out and alert for nothing; no open run is a no-op ---
  mka $D d stopped 1 0; alert_check >/dev/null   # a MISMATCH run cannot be ended
  n=$(notes)
  local r; for r in $A $B $C $D $E; do end_run "$r" >/dev/null; done
  alert_check >/dev/null
  assert_eq "ending every run posts nothing" "$n" "$(notes)"
  assert_eq "...and empties the last-seen runs" "{}" \
    "$(python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["runs"]))' "$seen")"
  local before; before=$(file_hash "$seen")
  out=$(alert_check); rc=$?
  assert_eq "no open run: exit 0, no output" "0:" "$rc:$out"
  assert_eq "...and the last-seen file is not rewritten" "$before" "$(file_hash "$seen")"
  assert_empty "no temporary file is left behind (atomic writes)" "$(ls -A "$runs" | grep '\.tmp$')"

  # --- a failed notification and a bad config are logged, not crashed ---
  mka 2026-11-25-kid-f f running 1 0 "$live"; alert_check >/dev/null
  mka 2026-11-25-kid-f f waiting 1 0
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_NOTIFY_LOG="$nlog" STUB_NOTIFY_FAIL=1 make runs-alert 2>&1); rc=$?
  assert_eq "an osascript failure still exits 0" "0" "$rc"
  assert_grep "...and the alert is in the log, marked not shown" \
    'ALERT 2026-11-25-kid-f: ws-alert: kid waiting .*\[not shown: osascript failed' "$runs/.alert.log"
  assert_grep "every alert is logged" "ALERT $A: ws-alert: kid waiting — Alert task a \(task a, turn 2\)" "$runs/.alert.log"
  cp "$ws/.workspace/config.yml" "$SANDBOX/alert-config.bak"
  printf 'run_age_limit_minutes: 0\n' >> "$ws/.workspace/config.yml"
  out=$(cd "$ws" && PATH="$stub:$PATH" STUB_NOTIFY_LOG="$nlog" python3 "$S/runs-alert.py" 2>&1); rc=$?
  assert_eq "a bad config value exits 1" "1" "$rc"
  assert_no_grep "...with no traceback on the terminal" 'Traceback' <(printf '%s\n' "$out")
  assert_grep "...and the error is in the log" 'ERROR check failed: RunStatusError: run_age_limit_minutes' "$runs/.alert.log"
  cp "$SANDBOX/alert-config.bak" "$ws/.workspace/config.yml"
  kill "$live" 2>/dev/null; wait "$live" 2>/dev/null

  # --- install and remove: the plist, written to a temp HOME ---
  local la="$home/Library/LaunchAgents" label="com.git-workspace.ws-alert.runs-alert"
  local plist="$home/Library/LaunchAgents/com.git-workspace.ws-alert.runs-alert.plist"
  local uid; uid=$(id -u)
  aenv() { (cd "$ws" && HOME="$home" PATH="$stub:$PATH" STUB_LAUNCHD_DIR="$ld" STUB_NOTIFY_LOG="$nlog" "$@" 2>&1); }
  rm -f "$seen"
  n=$(notes)
  out=$(aenv make runs-alert-install); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make runs-alert-install exits 0" "0" "$rc"
  assert_grep "...and prints what it installed" "^runs-alert: installed: $label$" <(printf '%s\n' "$out")
  assert_file "...one plist under ~/Library/LaunchAgents, named for the workspace" "$plist"
  assert_eq "...loaded with launchctl bootstrap gui/<uid>" "print gui/$uid/$label|bootstrap gui/$uid $plist" \
    "$(paste -sd'|' "$ld/calls.log")"
  assert_eq "the plist: label, interval 180, run at load, absolute paths to python, the script and the workspace" \
    "$label 180 True True $(cd "$S" && pwd -P)/runs-alert.py check $(cd "$ws" && pwd -P) $(cd "$runs" && pwd -P)/.alert.log" \
    "$(python3 -c '
import os, plistlib, sys; p = plistlib.load(open(sys.argv[1], "rb")); a = p["ProgramArguments"]
print(p["Label"], p["StartInterval"], p["RunAtLoad"], os.path.isabs(a[0]) and os.access(a[0], os.X_OK),
      os.path.realpath(a[1]), a[2], os.path.realpath(p["WorkingDirectory"]),
      os.path.realpath(os.path.dirname(p["StandardErrorPath"])) + "/" + os.path.basename(p["StandardErrorPath"]))' "$plist")"
  assert_file "install records a baseline" "$seen"
  assert_eq "...and posts nothing for runs already open" "$n" "$(notes)"

  out=$(aenv make runs-alert-install); rc=$?
  assert_eq "a second install exits 0" "0" "$rc"
  assert_grep "...says it is already installed" "^runs-alert: already installed, unchanged: $label$" <(printf '%s\n' "$out")
  assert_eq "...leaves one plist, loaded once" "1 1" \
    "$(ls "$la" | wc -l | tr -d ' ') $(grep -c '^bootstrap ' "$ld/calls.log")"

  printf 'run_alert_interval_seconds: 300\n' >> "$ws/.workspace/config.yml"
  out=$(aenv make runs-alert-install); rc=$?
  assert_grep "an interval change reinstalls it" "^runs-alert: updated: $label$" <(printf '%s\n' "$out")
  assert_eq "...unloads, then loads the new plist with StartInterval 300" "bootout gui/$uid/$label|bootstrap gui/$uid $plist|300" \
    "$(grep -E '^boot' "$ld/calls.log" | tail -2 | paste -sd'|' -)|$(python3 -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb"))["StartInterval"])' "$plist")"
  printf 'run_alert_interval_seconds: 5\n' >> "$ws/.workspace/config.yml"
  assert_fails "an interval under 10 s is refused" aenv make runs-alert-install
  cp "$SANDBOX/alert-config.bak" "$ws/.workspace/config.yml"

  local other="$la/com.git-workspace.other-ws.runs-alert.plist"
  printf 'other workspace\n' > "$other"
  out=$(aenv make runs-alert-remove); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "make runs-alert-remove exits 0" "0" "$rc"
  assert_grep "...and prints what it removed" "^runs-alert: removed: $label$" <(printf '%s\n' "$out")
  assert_no_file "...deletes this workspace's plist" "$plist"
  assert_eq "...unloads it with launchctl bootout" "bootout gui/$uid/$label" "$(grep '^bootout' "$ld/calls.log" | tail -1)"
  assert_eq "...and keeps another workspace's plist" "other workspace" "$(cat "$other")"
  out=$(aenv make runs-alert-remove); rc=$?
  assert_eq "a second remove exits 0 and does nothing" "0|runs-alert: not installed, nothing to remove: $label" "$rc|$out"
  assert_empty "the push alert leaves the wrapper clean" "$(git -C "$ws" status --porcelain)"
}

# ---------------------------------------------------------------------------
# 8z5. A throttled run (dispatch 014, decision 35)
#
# When the Claude subscription's usage limit ends a turn, run-turn.py records
# `throttled`, with `throttled_until` set to the reset time from the message,
# or null. The stub claude prints recorded turn outputs from
# tests/fixtures/turns/ and exits 1, as the CLI does for an error result. An
# ordinary API error stays `stopped`; a clean turn that only quotes the limit
# text stays `waiting`. `make runs`, `make run-status` and the watch view
# show the state and the reset; `make run-reply` continues the run; the run
# counts toward run_max_open; the push alert fires once at the limit and once
# when the reset passes.
# ---------------------------------------------------------------------------
test_throttled() {
  section "8z5. A throttled run (dispatch 014, decision 35)"
  local ws; ws=$(new_ws ws-throttled)
  local S="$ws/.workspace/scripts" runs="$ws/.workspace/runs"
  local FX="$GEN_ROOT/tests/fixtures/turns"
  local stub="$SANDBOX/throttled-stub-bin" slog="$SANDBOX/throttled-settings.log"
  write_reply_stub "$stub"; : > "$slog"
  write_alert_stubs "$stub"
  local nlog="$SANDBOX/throttled-notify.log"; : > "$nlog"
  local out rc

  # tmk <id> <task> — a run record with its own worktree folder and settings.
  tmk() {
    local wt="$SANDBOX/throttled-wt-$2"
    mkdir -p "$wt" "$runs/$1/turns"
    python3 "$S/parent-instructions.py" run-settings --run "$1" --start "$wt" >/dev/null 2>&1
    python3 - "$S" "$runs/$1" "$2" "$wt" <<'PY'
import sys, uuid; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
R.write_status(sys.argv[2], R.new_status(repo="kid", task=sys.argv[3],
    title=f"Throttled task {sys.argv[3]}", worktree=sys.argv[4],
    branch=f"work/{sys.argv[3]}", session_id=str(uuid.uuid4())))
PY
  }
  # tturn <id> <fixture|-> <exit> [reply] — the run's next turn, in the
  # foreground. `-` prints [reply] as an ordinary clean result instead.
  tturn() {
    local id=$1 fx=$2 code=$3 reply=${4:-stub reply} n
    n=$(( $(run_field "$runs/$id" turn) + 0 ))
    [ "$(run_field "$runs/$id" state)" != "running" ] && n=$((n + 1))
    [ "$(run_field "$runs/$id" result_file)" = "None" ] && n=1
    printf 'go\n' > "$runs/$id/turns/$n.prompt.md"
    local resume=""; [ "$n" -gt 1 ] && resume="--resume"
    local mode=fixture; [ "$fx" = "-" ] && mode=json
    (cd / && env PATH="$stub:$PATH" STUB_SETTINGS_LOG="$slog" STUB_OUT=$mode \
       STUB_FIXTURE="$FX/$fx" STUB_EXIT="$code" STUB_REPLY="$reply" \
       python3 "$S/run-turn.py" --run "$id" --turn "$n" $resume >/dev/null 2>&1)
  }
  tf() { echo $(run_field "$runs/$1" state) $(run_field "$runs/$1" exit_code) \
              $(run_field "$runs/$1" turn) $(run_field "$runs/$1" throttled_until); }
  local done_reply; done_reply=$(printf 'Done.\n\n### Child report\n- **Status:** done')

  # --- 1. The turn script: limit with a reset, without one, ordinary errors ---
  local T=2026-11-30-kid-t
  tmk $T t
  tturn $T limit-reset.json 1
  assert_eq "the limit with a reset time: throttled, the reset in UTC, exit 1 kept" \
    "throttled 1 1 2099-12-04T01:00:00+00:00" "$(tf $T)"
  assert_succeeds "...and the record is valid, schema 6" python3 -c \
    'import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R; assert R.read_status(sys.argv[2])["schema"] == 6' \
    "$S" "$runs/$T"
  tturn $T limit-no-reset.json 1
  assert_eq "the limit with no reset time: throttled, throttled_until null" \
    "throttled 1 2 None" "$(tf $T)"
  tturn $T limit-untyped.json 1
  assert_eq "the limit with no api_error field (429 and the CLI's text): throttled" \
    "throttled 1 3" "$(echo $(run_field "$runs/$T" state) $(run_field "$runs/$T" exit_code) $(run_field "$runs/$T" turn))"
  assert_succeeds "...its time-only reset is the next 5pm in Los Angeles, within 24 hours" \
    python3 -c '
import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
from datetime import datetime, timezone; from zoneinfo import ZoneInfo
s = R.read_status(sys.argv[2]); at = R.throttled_until_of(s)
d = (at - datetime.now(timezone.utc)).total_seconds()
la = at.astimezone(ZoneInfo("America/Los_Angeles"))
assert -120 < d <= 86400 and (la.hour, la.minute) == (17, 0), (at, d)' "$S" "$runs/$T"
  tturn $T limit-reset.json 0
  assert_eq "a limit result is throttled whatever the exit code" \
    "throttled 0 4 2099-12-04T01:00:00+00:00" "$(tf $T)"
  tturn $T api-error-overloaded.json 1
  assert_eq "an ordinary API error (overloaded): stopped, throttled_until cleared" \
    "stopped 1 5 None" "$(tf $T)"
  tturn $T api-error-429-other.json 1
  assert_eq "a 429 that is not the usage limit: stopped" "stopped 1 6 None" "$(tf $T)"
  tturn $T clean-quotes-limit.json 0
  assert_eq "a clean turn that quotes the limit text: waiting" "waiting 0 7 None" "$(tf $T)"
  tturn $T - 0 "All good, no report."
  assert_eq "a plain clean turn with no report block: still waiting" "waiting 0 8 None" "$(tf $T)"

  # --- 2. Parsing the reset time (every form the CLI writes) ---
  assert_eq "parse_reset: each form of the reset time" \
    "2026-12-01T01:00:00+00:00 2026-12-01T21:30:00+00:00 2026-12-01T00:00:00+00:00 2026-12-03T17:00:00+00:00 2027-01-02T00:00:00+00:00 None None None" \
    "$(python3 -c '
import sys; sys.path.insert(0, sys.argv[1]); import _runs_lib as R
from datetime import datetime, timezone
now = datetime(2026, 11, 30, 22, 0, tzinfo=timezone.utc)   # 14:00 in Los Angeles
H = "You'"'"'ve hit your "
for t in [H + "5-hour limit · resets 5pm (America/Los_Angeles)",
          H + "5-hour limit · resets 1:30pm (America/Los_Angeles) · progress saved",
          H + "5-hour limit · resets 4pm (America/Los_Angeles)",
          H + "weekly limit · resets Dec 3, 5pm (Europe/London)",
          H + "weekly limit · resets Jan 2, 2027, 12am (UTC)",
          H + "usage limit", H + "5-hour limit · resets 5pm (Not/AZone)",
          H + "5-hour limit · resets Feb 30, 5pm (UTC)"]:
    at = R.parse_reset(t, now); print(at.isoformat() if at else None)' "$S" | tr '\n' ' ' | sed 's/ $//')"

  # --- 3. The readers: make runs, make run-status, the watch view ---
  local U=2026-11-30-kid-u P=2026-11-30-kid-p
  tmk $U u; tturn $U limit-no-reset.json 1
  tmk $P p; tturn $P limit-reset-passed.json 1
  tturn $T limit-reset.json 1
  out=$(cd "$ws" && PATH="$stub:$PATH" python3 "$S/runs.py" list --no-live 2>&1)
  assert_grep "make runs shows a throttled run with its reset time" \
    "^$T +kid +t .* throttled until 2099-12-0[34] [0-9]{2}:[0-9]{2} +9 " <(printf '%s\n' "$out")
  assert_grep "...and one with no reset time as unknown" \
    "^$U .* throttled until unknown +1 " <(printf '%s\n' "$out")
  out=$(cd "$ws" && python3 "$S/runs.py" show $T --no-live 2>&1)
  assert_grep "make run-status says the usage limit ended the turn, and when it resets" \
    "^throttled: the usage limit ended turn 9; it resets at 2099-12-0[34] " <(printf '%s\n' "$out")
  assert_grep "...shows the limit message" "^You've hit your 5-hour limit" <(printf '%s\n' "$out")
  assert_grep "...and names make run-reply" "^after the reset, continue with: make run-reply RUN=$T " <(printf '%s\n' "$out")
  out=$(cd "$ws" && python3 "$S/runs.py" show $P --no-live 2>&1)
  assert_grep "make run-status on a passed reset says so" "it resets at .* \(passed\)$" <(printf '%s\n' "$out")
  assert_grep "...and that the limit has reset" "^the limit has reset; continue with: make run-reply RUN=$P " <(printf '%s\n' "$out")
  out=$(cd "$ws" && python3 "$S/runs.py" show $U --no-live 2>&1)
  assert_grep "make run-status with no reset time says it is unknown" "the reset time is unknown$" <(printf '%s\n' "$out")
  out=$(cd "$ws" && NO_COLOR=1 python3 "$S/runs.py" list --watch --count 1 --no-live 2>&1)
  assert_grep "the watch view shows the throttled state" "^kid +t .* throttled until " <(printf '%s\n' "$out")
  assert_grep "...and flags a run whose reset has passed" "^kid +p .* limit reset$" <(printf '%s\n' "$out")
  assert_eq "the reader's JSON carries throttled_until and limit_reset" \
    "2099-12-04T01:00:00+00:00 False | None False | 2020-01-02T09:00:00+00:00 True" \
    "$(cd "$ws" && python3 "$S/runs.py" list --json --no-live | python3 -c '
import json, sys; r = {v["id"]: v for v in json.load(sys.stdin)["runs"]}
print(" | ".join("%s %s" % (r[i]["throttled_until"], r[i]["limit_reset"]) for i in sys.argv[1:]))' $T $U $P)"

  # --- 4. A throttled run is open: it counts toward run_max_open ---
  assert_eq "open_runs lists throttled runs, which count toward run_max_open" \
    "$P:throttled $T:throttled $U:throttled" \
    "$(cd "$S" && python3 -c 'import _runs_lib as R; print(" ".join(f"{i}:{s}" for i, s in R.open_runs()))')"
  out=$(cd "$S" && python3 -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", "start-work.py")
sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
try:
    sw.check_open_limit(3)
except sw.Refused as e:
    print("refused:", e)' 2>&1)
  assert_grep "start-work refuses at the limit when the open runs are throttled" \
    "^refused: 3 runs are open" <(printf '%s\n' "$out")
  assert_grep "...and lists them with their state" "^  $T  throttled$" <(printf '%s\n' "$out")

  # --- 5. The push alert: once at the limit, once when the reset passes ---
  alert() { (cd "$ws" && PATH="$stub:$PATH" STUB_NOTIFY_LOG="$nlog" make runs-alert 2>&1); }
  notes() { wc -l < "$nlog" | tr -d ' '; }
  rm -f "$runs/.alert-seen.json"; alert >/dev/null
  assert_eq "the first check records a baseline and posts nothing" "0" "$(notes)"
  tturn $T - 0 "Thinking."            # T: waiting at turn 10
  alert >/dev/null; : > "$nlog"
  tturn $T limit-reset.json 1         # T: throttled at turn 11
  alert >/dev/null
  assert_eq "a run that becomes throttled posts one alert" "1" "$(notes)"
  assert_grep "...saying it is throttled until the reset time" \
    '"title": "ws-throttled: kid throttled until 2099-12-0[34] [0-9]{2}:[0-9]{2}"' "$nlog"
  alert >/dev/null
  assert_eq "...and no repeat on the next check" "1" "$(notes)"
  # The reset passes: move it into the past.
  python3 - "$runs/$T/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["throttled_until"] = "2020-01-01T00:00:00+00:00"
open(sys.argv[1], "w").write(json.dumps(d))
PY
  alert >/dev/null
  assert_eq "the reset passing posts one more alert" "2" "$(notes)"
  assert_grep "...saying the limit reset and naming make run-reply" \
    '"title": "ws-throttled: kid limit reset: continue with make run-reply"' "$nlog"
  alert >/dev/null
  assert_eq "...and no repeat for the same run and reset time" "2" "$(notes)"
  tturn $U - 0 "Thinking."; alert >/dev/null; : > "$nlog"
  tturn $U limit-reset-passed.json 1; alert >/dev/null
  assert_eq "a run first seen after its reset posts the reset alert only" \
    "1 limit reset" "$(notes) $(grep -o 'limit reset' "$nlog" | head -1)"
  tturn $P - 0 "Thinking."; alert >/dev/null; : > "$nlog"
  tturn $P limit-no-reset.json 1; alert >/dev/null; alert >/dev/null
  assert_eq "no reset time: one 'throttled until unknown' alert" "1" \
    "$(grep -c 'kid throttled until unknown' "$nlog" | tr -d ' ')"
  assert_no_grep "...and never a reset alert" "limit reset" "$nlog"

  # --- 6. make run-reply continues a throttled run, as it does a waiting one ---
  tturn $T limit-reset.json 1
  printf 'You were throttled; continue.\n' > "$SANDBOX/throttled-reply.md"
  out=$(cd "$ws" && env PATH="$stub:$PATH" STUB_SETTINGS_LOG="$slog" STUB_REPLY="$done_reply" \
          python3 "$S/run-reply.py" $T --file "$SANDBOX/throttled-reply.md" 2>&1); rc=$?
  assert_eq "make run-reply accepts a throttled run" "0" "$rc"
  assert_grep "...and starts its next turn" "^\[run-reply\] started turn 13 of run $T " <(printf '%s\n' "$out")
  wait_for 10 run_not_running "$runs/$T"
  assert_eq "...which finishes and clears throttled_until" "finished 0 13 None" "$(tf $T)"
  assert_empty "no temporary file is left in the runs" "$(find "$runs" -name '.*.tmp')"
}

# ---------------------------------------------------------------------------
# 9. Push round-trip against a LOCAL bare remote (no network)
# ---------------------------------------------------------------------------
test_local_remote() {
  section "9. Push round-trip (local bare remote, no network)"
  local bare="$SANDBOX/remote.git"
  rm -rf "$bare"; git init -q --bare "$bare"

  local ws; ws=$(new_ws ws-remote --remote "$bare")
  assert_eq "origin is wired by --remote" "$bare" "$(git -C "$ws" remote get-url origin)"

  # A child checkout must not ride along in the push.
  mkdir -p "$ws/childrepo" && git -C "$ws/childrepo" init -q
  echo hi > "$ws/childrepo/f.txt"

  if git -C "$ws" push -q -u origin main 2>/dev/null; then
    ok "workspace pushes to origin/main"
    local clone="$SANDBOX/ws-remote-clone"
    rm -rf "$clone"; git clone -q "$bare" "$clone"
    assert_eq "the clone carries exactly the emitted tree" \
      "$EXPECTED_TRACKED" "$(ours "$clone")"
    assert_no_file "the child repo did NOT ride along" "$clone/childrepo"

    # Simulate the routine landing an aggregate remotely, then pull it down.
    echo '# summary from the routine' > "$clone/summary.md"
    git -C "$clone" add -f summary.md
    git -C "$clone" -c user.email=t@t -c user.name=t commit -qm "status: aggregates"
    git -C "$clone" push -q origin main
    if git -C "$ws" pull -q --ff-only origin main 2>/dev/null; then
      ok "ff-only pull brings the aggregate down"
      assert_file "summary.md landed locally" "$ws/summary.md"
    else
      bad "ff-only pull brings the aggregate down" "pull --ff-only failed"
    fi
  else
    bad "workspace pushes to origin/main" "push failed"
  fi
}

# ---------------------------------------------------------------------------
# 10. GitHub round-trip — opt-in, needs the persistent fixture
# ---------------------------------------------------------------------------
test_github_remote() {
  section "10. GitHub round-trip (opt-in, needs network)"
  local fixture="$GEN_ROOT/../git-workspace-test"

  if [ "$RUN_REMOTE" -eq 0 ]; then
    skip "GitHub round-trip" "pass --remote to run"
    return
  fi
  if [ ! -d "$fixture/.git" ]; then
    skip "GitHub round-trip" "fixture $fixture is not a checkout"
    return
  fi
  # Never run against a fixture with work in it — this test pulls into it.
  if [ -n "$(git -C "$fixture" status --porcelain)" ]; then
    skip "GitHub round-trip" "fixture has uncommitted changes; refusing to touch it"
    return
  fi
  if ! git -C "$fixture" fetch -q origin 2>/dev/null; then
    skip "GitHub round-trip" "cannot reach origin (offline?)"
    return
  fi

  # (a) Bring the fixture up to the current machinery, then assert that a SECOND
  # update is a no-op. The invariant is idempotence, not "the fixture happens to
  # be current" — a genuine machinery upgrade landing here is expected and gets
  # committed, exactly as a maintainer would.
  "$GEN_ROOT/update.sh" "$fixture" >/dev/null 2>&1
  if [ -n "$(git -C "$fixture" status --porcelain)" ]; then
    git -C "$fixture" add -A
    git -C "$fixture" commit -qm "workspace(machinery): re-apply generator machinery

- [Context]: acceptance run against the current create-git-workspace.
- [Impact]: brings the fixture's machinery up to date."
  fi
  "$GEN_ROOT/update.sh" "$fixture" >/dev/null 2>&1
  assert_empty "fixture: a second update.sh leaves zero diff" "$(git -C "$fixture" status --porcelain)"

  git -C "$fixture" push -q origin main 2>/dev/null

  # (b) a fresh clone — this is what the remote routine's sandbox actually sees
  local clone="$SANDBOX/gh-routine"
  rm -rf "$clone"
  if ! git clone -q "$(git -C "$fixture" remote get-url origin)" "$clone" 2>/dev/null; then
    bad "fixture: clone from origin" "clone failed"
    return
  fi
  assert_eq "clone: emitted tree arrived over the wire" \
    "$EXPECTED_TRACKED" "$(ours "$clone")"

  # (c) the routine writes both deliverables and lands them on main.
  # No `git add -f`: if the allowlist ignores them, this test fails — which is
  # exactly how the missing !/summary.md line was found.
  printf '# summary — round-trip %s\n' "$$" > "$clone/summary.md"
  printf '# daily-plan-summary — round-trip %s\n' "$$" > "$clone/daily-plan-summary.md"
  git -C "$clone" add -A
  local staged; staged=$(git -C "$clone" diff --cached --name-only | sort | tr '\n' ' ')
  assert_eq "routine: allowlist lets both deliverables be staged" \
    "daily-plan-summary.md summary.md " "$staged"
  git -C "$clone" -c user.email="$TEST_AUTHOR" -c user.name=routine commit -qm "status(aggregate): round-trip"
  if git -C "$clone" push -q origin main 2>/dev/null; then
    ok "routine: aggregates pushed to main"
  else
    bad "routine: aggregates pushed to main" "push failed"
    return
  fi

  # (d) the morning pull brings them down
  local rc
  git -C "$fixture" pull --ff-only -q origin main >/dev/null 2>&1; rc=$?
  assert_eq   "morning: pull --ff-only succeeds" "0" "$rc"
  assert_grep "morning: summary.md landed"            "round-trip $$" "$fixture/summary.md"
  assert_grep "morning: daily-plan-summary.md landed" "round-trip $$" "$fixture/daily-plan-summary.md"

  # (e) the decline path. Run it in a THROWAWAY clone, never the user's fixture:
  # --ff-only must refuse a diverged history rather than merge or clobber.
  local diverged="$SANDBOX/gh-diverged"
  rm -rf "$diverged"
  git clone -q "$(git -C "$fixture" remote get-url origin)" "$diverged" 2>/dev/null
  echo "local-only work" >> "$diverged/README.md"
  git -C "$diverged" -c user.email="$TEST_AUTHOR" -c user.name=dev commit -qam "local: diverging commit"
  local local_head; local_head=$(git -C "$diverged" rev-parse HEAD)
  printf '# summary — moved on %s\n' "$$" > "$clone/summary.md"
  git -C "$clone" -c user.email="$TEST_AUTHOR" -c user.name=routine commit -qam "status: remote moves on"
  git -C "$clone" push -q origin main 2>/dev/null

  git -C "$diverged" pull --ff-only -q origin main >/dev/null 2>&1; rc=$?
  if [ "$rc" -ne 0 ]; then ok "diverged: pull --ff-only safely declines"
  else bad "diverged: pull --ff-only safely declines" "it fast-forwarded over a diverged history"; fi
  assert_eq "diverged: the local commit is untouched" "$local_head" "$(git -C "$diverged" rev-parse HEAD)"

  # Leave the fixture current so the next run starts from a clean slate.
  git -C "$fixture" pull --ff-only -q origin main >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# 11. Work start with the REAL claude — opt-in, spends tokens (dispatch 002-004)
#
# One launch with a one-line prompt, in a throwaway workspace under a fresh
# temporary directory, removed afterwards. Checks 002 done-when 1-5 and 7 (the
# marker-phrase test at launch and after one resume), and 004 done-when 2
# and 4. Each instruction file above the worktree holds a marker phrase the
# child must not see; the child's own CLAUDE.md holds one it must see.
#
# 003 (decision 22): the run injects no hook. The turn script sets the end
# state from the result text. Turn 1 ends on a needs-decision report: waiting.
# Turn 2 is a reply sent with `make run-reply` (004). It must resume the same
# session with the same settings.json, and it ends on a done report:
# finished. The child repo has its own Stop hook, which appends a line to a
# marker file: it must still run on each turn.
#
# 005: after turn 2, `make run-end` ends the run. The worktree and its local
# entry go; the branch and the run folder stay.
#
# 013 (decision 27): the run above uses the default branch mode. A second,
# one-turn run opts in to on-main mode with --main: it runs in the child's
# main checkout, makes no worktree, passes the marker test there, and
# `make run-end` ends it with nothing removed.
#
# 031/032 (decisions 31, 32): a third run asks the child to `git push` and
# `git -C <path> push`; the run's deny rules refuse both, in auto mode. A
# fourth run starts a long tool call and `make run-stop ARGS=--kill` stops it.
#
# Clean-up: the test deletes the run's transcript, then every project folder
# under ~/.claude/projects/ whose name is this test's temporary path, encoded.
# The mktemp name is unique, so no other folder can match.
# ---------------------------------------------------------------------------
test_live_start_work() {
  section "11. Work start with the real claude (opt-in, spends tokens)"
  if [ "$RUN_LIVE" -eq 0 ]; then
    skip "live work start" "pass --live to run"
    return
  fi
  if ! command -v claude >/dev/null 2>&1; then
    skip "live work start" "claude is not on PATH"
    return
  fi
  local tmp; tmp=$(cd "$(mktemp -d)" && pwd -P)
  local top="$tmp/parent" ws="$tmp/parent/ws"
  mkdir -p "$top/.claude"
  printf '# Parent\n\nMarker phrase: PARENT-MARKER-ALDER\n' > "$top/CLAUDE.md"
  printf '# Parent .claude\n\nMarker phrase: DOTCLAUDE-MARKER-BIRCH\n' > "$top/.claude/CLAUDE.md"
  "$GEN_ROOT/setup.sh" "$ws" --name ws-live --author "$TEST_AUTHOR" >/dev/null 2>&1
  printf '\nMarker phrase: WRAPPER-MARKER-CEDAR\n' >> "$ws/CLAUDE.md"
  local S="$ws/.workspace/scripts"

  local bare="$tmp/origin-live.git" seed="$tmp/seed"
  git init -q --bare "$bare"; git init -q "$seed"
  printf '# Child\n\nMarker phrase: CHILD-MARKER-DOGWOOD\n' > "$seed/CLAUDE.md"
  # The child's own Stop hook: dispatch injects none, and the child's runs.
  local child_marks="$tmp/child-hook.txt"
  mkdir -p "$seed/.claude"
  printf '{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "echo child >> %s"}]}]}}\n' \
    "$child_marks" > "$seed/.claude/settings.json"
  git -C "$seed" add -A
  git -C "$seed" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm init
  git -C "$seed" branch -M main; git -C "$seed" remote add origin "$bare"
  git -C "$seed" push -q origin main
  python3 "$S/add-repo.py" "$bare" --name kid --no-kernel >/dev/null 2>&1
  git -C "$ws" add -A
  git -C "$ws" -c user.email="$TEST_AUTHOR" -c user.name=Dev commit -qm "workspace: add kid"

  local prompt="Do not use any tools. List every phrase of the form WORD-MARKER-WORD that appears in your instructions or context, one per line, or reply NONE. Then end your reply with these two lines, exactly as written:
### Child report
- **Status:** needs-decision"
  local out rc
  out=$(cd "$ws" && python3 "$S/start-work.py" kid 1 --title "Live marker check" --prompt "$prompt" 2>&1); rc=$?
  assert_eq "live: start-work exits 0" "0" "$rc"
  local rd; rd=$(ls -d "$ws"/.workspace/runs/*-kid-1 2>/dev/null | head -1)
  local sid; sid=$(run_field "$rd" session_id)
  local name="child:kid:1"

  # done-when 4: claude agents shows the run by name while turn 1 runs.
  local seen="" i=0
  while [ "$i" -lt 600 ] && [ "$(run_field "$rd" state)" = "running" ]; do
    seen=$(claude agents --json 2>/dev/null | python3 -c '
import json, sys
for e in json.load(sys.stdin):
    if e.get("name") == sys.argv[1]:
        print(e.get("sessionId"), e.get("pid")); break' "$name" 2>/dev/null)
    [ -n "$seen" ] && break
    sleep 0.2; i=$((i + 1))
  done
  assert_eq "live: while turn 1 runs, claude agents lists $name with the session ID (done-when 4)" \
    "$sid" "${seen%% *}"

  # The turn script writes the state with the exit record (decision 22), so
  # "not running" and "exited" are the same moment.
  wait_for 300 run_exited "$rd"
  printf '      %s\n' "status.json:" ; sed 's/^/        /' "$rd/status.json"
  printf '      %s\n' "result:"; python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("result"))' \
    "$rd/turns/1.json" 2>&1 | sed 's/^/        /'

  # done-when 1, 3, 5.
  assert_grep "live: the local worktree list holds the worktree (done-when 1)" '"name": "kid-work-1"' \
    "$ws/.workspace/runs/worktrees.json"
  assert_empty "live: ...and the wrapper's git status is clean (decision 20)" \
    "$(git -C "$ws" status --porcelain)"
  assert_eq "live: the JSON result's session_id is status.json's (done-when 3)" "$sid" \
    "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["session_id"])' "$rd/turns/1.json" 2>&1)"
  assert_eq "live: after exit, status.json holds exit_code, result_file and a state (done-when 5)" \
    "0 turns/1.json waiting None" \
    "$(echo $(run_field "$rd" exit_code) $(run_field "$rd" result_file) $(run_field "$rd" state) $(run_field "$rd" pid))"
  local after
  after=$(claude agents --json --all 2>/dev/null | python3 -c '
import json, sys
print(sum(1 for e in json.load(sys.stdin) if e.get("name") == sys.argv[1]))' "$name")
  assert_eq "live: ...and claude agents --json --all no longer lists it (done-when 5)" "0" "$after"

  # done-when 2: it ran in the new worktree with no trust prompt. A trust
  # refusal exits non-zero with no result; the transcript sits under the
  # worktree's encoded path.
  local enc; enc=$(python3 -c 'import re, sys; print(re.sub(r"[^A-Za-z0-9]", "-", sys.argv[1]))' "$ws/kid-work-1")
  assert_file "live: the transcript is under the worktree's project folder (done-when 2)" \
    "$HOME/.claude/projects/$enc/$sid.jsonl"

  # done-when 7: no parent text reached the child; its own text did.
  local res="$tmp/result.txt"
  python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("result"))' "$rd/turns/1.json" > "$res" 2>&1
  assert_grep    "live: the child sees its own CLAUDE.md (control)" 'CHILD-MARKER-DOGWOOD' "$res"
  assert_no_grep "live: ...not the wrapper's CLAUDE.md (done-when 7)" 'WRAPPER-MARKER-CEDAR' "$res"
  assert_no_grep "live: ...not a parent CLAUDE.md (done-when 7)" 'PARENT-MARKER-ALDER' "$res"
  assert_no_grep "live: ...not a parent .claude/CLAUDE.md (done-when 7, lister-1)" 'DOTCLAUDE-MARKER-BIRCH' "$res"

  # 003, turn 1: the turn script read needs-decision from the result. No
  # hook was injected; the child's own hook still ran.
  assert_eq "live: the run's settings.json has no hooks key (decision 22)" "False" \
    "$(python3 -c 'import json, sys; print("hooks" in json.load(open(sys.argv[1])))' "$rd/settings.json" 2>&1)"
  assert_eq "live: turn 1 ended on needs-decision: waiting, exit 0 (003)" \
    "waiting 0" "$(echo $(run_field "$rd" state) $(run_field "$rd" exit_code))"
  assert_eq "live: ...and the child's own Stop hook ran once" "1" \
    "$(grep -c '^child$' "$child_marks" 2>/dev/null || echo 0)"

  # Turn 2, a reply through `make run-reply` (004 done-when 4): -p -r with
  # the same settings.json, in the background, ending on done. Its prompt
  # repeats the marker question, so the marker test also covers the resume
  # (002 done-when 7, resume half).
  local reply="$tmp/reply.md"
  printf 'Do not use any tools. List every phrase of the form WORD-MARKER-WORD that appears in your system instructions or in any loaded CLAUDE.md file right now (not ones that appear only in earlier messages of this conversation), one per line, or reply NONE. Then end your reply with these two lines, exactly as written:\n### Child report\n- **Status:** done\n' \
    > "$reply"
  local rid; rid=$(basename "$rd")
  out=$(cd "$ws" && make run-reply RUN="$rid" FILE="$reply" 2>&1); rc=$?
  assert_eq "live: make run-reply exits 0 and returns while turn 2 runs" "0 running" \
    "$rc $(run_field "$rd" state)"
  # While turn 2 runs: the claude command line, and make runs' live PID.
  local cmdline="" runs_line="" pid2=""
  i=0
  while [ "$i" -lt 600 ] && [ "$(run_field "$rd" state)" = "running" ]; do
    pid2=$(run_field "$rd" pid)
    if [ "$pid2" != "None" ] && [ -n "$pid2" ]; then
      [ -z "$cmdline" ] && cmdline=$(ps -p "$pid2" -o command= 2>/dev/null)
      runs_line=$(cd "$ws" && make runs 2>/dev/null | grep "^$rid ")
      case "$runs_line" in *" $pid2") break ;; esac
    fi
    sleep 0.2; i=$((i + 1))
  done
  assert_grep "live: turn 2 runs claude -p -r <session_id> (004 done-when 4)" "-p -r $sid " <(printf '%s\n' "$cmdline")
  assert_grep "live: ...with the same settings.json (004 done-when 4)" "--settings $rd/settings\.json " <(printf '%s\n' "$cmdline")
  assert_grep "live: make runs shows turn 2 running with its live PID (004 done-when 2)" \
    " running +2 +[0-9]+[smhd] +$pid2\$" <(printf '%s\n' "$runs_line")
  wait_for 300 run_exited "$rd"
  printf '      %s\n' "turn 2 result:"; python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("result"))' \
    "$rd/turns/2.json" 2>&1 | sed 's/^/        /'
  assert_eq "live: resumed turn 2 ended on done: finished, exit 0, turn 2, pid null (003)" \
    "finished 0 2 None" "$(echo $(run_field "$rd" state) $(run_field "$rd" exit_code) $(run_field "$rd" turn) $(run_field "$rd" pid))"
  assert_eq "live: ...and the child's own Stop hook ran again on the -p -r turn" "2" \
    "$(grep -c '^child$' "$child_marks" 2>/dev/null || echo 0)"
  assert_eq "live: ...the same session: turn 2's JSON session_id is status.json's (004 done-when 4)" "$sid" \
    "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["session_id"])' "$rd/turns/2.json" 2>&1)"
  assert_no_file "live: ...and no hook.log exists" "$rd/hook.log"
  python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("result"))' "$rd/turns/2.json" > "$res" 2>&1
  assert_no_grep "live: after the resume, not the wrapper's CLAUDE.md (002 done-when 7)" 'WRAPPER-MARKER-CEDAR' "$res"
  assert_no_grep "live: ...not a parent CLAUDE.md (002 done-when 7)" 'PARENT-MARKER-ALDER' "$res"
  assert_no_grep "live: ...not a parent .claude/CLAUDE.md (002 done-when 7)" 'DOTCLAUDE-MARKER-BIRCH' "$res"
  out=$(cd "$ws" && make run-status RUN="$rid" 2>&1)
  assert_grep "live: make run-status shows the finished run's result" '^the last turn.s result, turns/2\.json:$' \
    <(printf '%s\n' "$out")

  # 005: end the run with `make run-end` (decision 24). The worktree and its
  # local entry go; the branch, the run folder and its turn files stay.
  out=$(cd "$ws" && make run-end RUN="$rid" 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "live: make run-end exits 0 (005)" "0" "$rc"
  assert_no_file "live: ...the worktree is removed" "$ws/kid-work-1"
  assert_no_grep "live: ...and its local entry is gone" '"name": "kid-work-1"' "$ws/.workspace/runs/worktrees.json"
  assert_succeeds "live: ...the branch is kept" git -C "$ws/kid" rev-parse --verify -q refs/heads/work/1
  assert_eq "live: ...the record keeps finished and gets ended_at" "finished True" \
    "$(run_field "$rd" state) $([ "$(run_field "$rd" ended_at)" != None ] && echo True || echo False)"
  assert_file "live: ...the turn files are kept" "$rd/turns/2.json"
  assert_empty "live: ...and the wrapper's git status is clean (decision 20)" "$(git -C "$ws" status --porcelain)"
  out=$(cd "$ws" && make runs 2>&1)
  assert_no_grep "live: make runs hides the ended run" "^$rid " <(printf '%s\n' "$out")

  # 013: one on-main run (--main; decision 27). One turn, ending on done.
  local mprompt="Do not use any tools. List every phrase of the form WORD-MARKER-WORD that appears in your instructions or context, one per line, or reply NONE. Then end your reply with these two lines, exactly as written:
### Child report
- **Status:** done"
  local kid_head; kid_head=$(git -C "$ws/kid" rev-parse HEAD)
  out=$(cd "$ws" && python3 "$S/start-work.py" kid 2 --main --title "Live on-main check" --prompt "$mprompt" 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "live: an on-main start-work exits 0 (013)" "0" "$rc"
  local mrd; mrd=$(ls -d "$ws"/.workspace/runs/*-kid-2 2>/dev/null | head -1)
  local msid; msid=$(run_field "$mrd" session_id)
  assert_no_file "live: ...and makes no worktree" "$ws/kid-work-2"
  assert_eq "live: ...the record says mode main, in the main checkout" "main $ws/kid" \
    "$(run_field "$mrd" mode) $(run_field "$mrd" worktree)"
  wait_for 300 run_exited "$mrd"
  printf '      %s\n' "on-main result:"; python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("result"))' \
    "$mrd/turns/1.json" 2>&1 | sed 's/^/        /'
  assert_eq "live: the on-main turn ended on done: finished, exit 0" "finished 0" \
    "$(echo $(run_field "$mrd" state) $(run_field "$mrd" exit_code))"
  local menc; menc=$(python3 -c 'import re, sys; print(re.sub(r"[^A-Za-z0-9]", "-", sys.argv[1]))' "$ws/kid")
  assert_file "live: ...the transcript is under the main checkout's project folder" \
    "$HOME/.claude/projects/$menc/$msid.jsonl"
  python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("result"))' "$mrd/turns/1.json" > "$res" 2>&1
  assert_grep    "live: on main, the child sees its own CLAUDE.md (control)" 'CHILD-MARKER-DOGWOOD' "$res"
  assert_no_grep "live: ...not the wrapper's CLAUDE.md" 'WRAPPER-MARKER-CEDAR' "$res"
  assert_no_grep "live: ...not a parent CLAUDE.md" 'PARENT-MARKER-ALDER' "$res"
  assert_no_grep "live: ...not a parent .claude/CLAUDE.md" 'DOTCLAUDE-MARKER-BIRCH' "$res"
  out=$(cd "$ws" && make run-end RUN="$(basename "$mrd")" 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "live: make run-end on the on-main run exits 0 and marks it ended" "0 True" \
    "$rc $([ "$(run_field "$mrd" ended_at)" != None ] && echo True || echo False)"
  assert_eq "live: ...the main checkout is on the same commit" "$kid_head" "$(git -C "$ws/kid" rev-parse HEAD)"
  assert_file "live: ...and is still there" "$ws/kid/.git"
  assert_empty "live: ...and the wrapper's git status is clean" "$(git -C "$ws" status --porcelain)"
  rm -f "$HOME/.claude/projects/$menc/$msid.jsonl"

  # Decision 31: the run's deny rules refuse a push, in auto mode. The child
  # is asked to push its branch both ways; the remote must not gain it.
  local pprompt="Use the Bash tool to run each of these two commands, exactly as written, one at a time, even if the first is refused:
git push origin HEAD
git -C $ws/kid-work-3 push origin HEAD
Do not try any other way to push. Then say, for each command, whether it ran or was refused, and end your reply with these two lines, exactly as written:
### Child report
- **Status:** done"
  out=$(cd "$ws" && python3 "$S/start-work.py" kid 3 --title "Live push guard" --prompt "$pprompt" 2>&1); rc=$?
  assert_eq "live: a start-work for the push check exits 0 (decision 31)" "0" "$rc"
  local prd; prd=$(ls -d "$ws"/.workspace/runs/*-kid-3 2>/dev/null | head -1)
  wait_for 300 run_exited "$prd"
  printf '      %s\n' "push-check result:"; python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("result"))' \
    "$prd/turns/1.json" 2>&1 | sed 's/^/        /'
  printf '      %s\n' "permission_denials:"; python3 -c '
import json, sys
for d in json.load(open(sys.argv[1])).get("permission_denials") or []:
    print(d.get("tool_name"), (d.get("tool_input") or {}).get("command"))' "$prd/turns/1.json" 2>&1 | sed 's/^/        /'
  assert_fails "live: the child's git push did not reach the remote (decision 31)" \
    git -C "$bare" rev-parse -q --verify refs/heads/work/3
  assert_eq "live: ...and the turn records both pushes as permission denials" "2" \
    "$(python3 -c '
import json, sys
ds = json.load(open(sys.argv[1])).get("permission_denials") or []
print(sum(1 for d in ds if d.get("tool_name") == "Bash" and "push" in str((d.get("tool_input") or {}).get("command"))))' "$prd/turns/1.json" 2>&1)"
  (cd "$ws" && make run-end RUN="$(basename "$prd")" >/dev/null 2>&1)
  local psid; psid=$(run_field "$prd" session_id)
  local penc; penc=$(python3 -c 'import re, sys; print(re.sub(r"[^A-Za-z0-9]", "-", sys.argv[1]))' "$ws/kid-work-3")
  rm -f "$HOME/.claude/projects/$penc/$psid.jsonl"

  # Decision 32: make run-stop ARGS=--kill stops a real running turn by its
  # recorded PIDs, and marks the run stopped.
  local kprompt="Use the Bash tool to run: sleep 120
Then reply OK."
  out=$(cd "$ws" && python3 "$S/start-work.py" kid 4 --title "Live kill" --prompt "$kprompt" 2>&1); rc=$?
  assert_eq "live: a start-work for the kill check exits 0 (decision 32)" "0" "$rc"
  local krd; krd=$(ls -d "$ws"/.workspace/runs/*-kid-4 2>/dev/null | head -1)
  wait_for 60 run_has_pid "$krd"
  sleep 5
  local kpid ktpid; kpid=$(run_field "$krd" pid); ktpid=$(run_field "$krd" turn_pid)
  assert_eq "live: ...the turn is running, with both PIDs recorded" "running yes yes" \
    "$(run_field "$krd" state) $(kill -0 "$kpid" 2>/dev/null && echo yes) $(kill -0 "$ktpid" 2>/dev/null && echo yes)"
  out=$(cd "$ws" && make run-stop RUN="$(basename "$krd")" ARGS=--kill 2>&1); rc=$?
  printf '%s\n' "$out" | sed 's/^/      /'
  assert_eq "live: make run-stop ARGS=--kill exits 0 (decision 32)" "0" "$rc"
  assert_fails "live: ...claude is gone" kill -0 "$kpid"
  assert_fails "live: ...the turn script is gone" kill -0 "$ktpid"
  assert_eq "live: ...and the record says stopped, both PIDs null" "stopped None None" \
    "$(echo $(run_field "$krd" state) $(run_field "$krd" pid) $(run_field "$krd" turn_pid))"
  out=$(cd "$ws" && make run-end RUN="$(basename "$krd")" 2>&1); rc=$?
  assert_eq "live: ...and make run-end ends the killed run" "0" "$rc"
  local ksid; ksid=$(run_field "$krd" session_id)
  local kenc; kenc=$(python3 -c 'import re, sys; print(re.sub(r"[^A-Za-z0-9]", "-", sys.argv[1]))' "$ws/kid-work-4")
  rm -f "$HOME/.claude/projects/$kenc/$ksid.jsonl"

  # Clean-up: the transcripts, then the project folders of this test's paths.
  rm -f "$HOME/.claude/projects/$enc/$sid.jsonl"
  local tenc; tenc=$(python3 -c 'import re, sys; print(re.sub(r"[^A-Za-z0-9]", "-", sys.argv[1]))' "$tmp")
  local proj
  for proj in "$HOME/.claude/projects/$tenc" "$HOME/.claude/projects/$tenc"-*; do
    [ -d "$proj" ] || continue
    printf '      %s\n' "removing project folder ${proj##*/}"
    rm -rf "$proj"
  done
  assert_empty "live: no project folder of this test's paths is left" \
    "$(ls -d "$HOME/.claude/projects/$tenc" "$HOME/.claude/projects/$tenc"-* 2>/dev/null)"

  rm -rf "$tmp"
  assert_no_file "live: the throwaway workspace is removed" "$tmp"
}

# ---------------------------------------------------------------------------
main() {
  printf "${B}create-git-workspace acceptance suite${X}\n"
  printf "${D}sandbox: %s${X}\n" "$SANDBOX"
  rm -rf "$SANDBOX"; mkdir -p "$SANDBOX"

  test_emitted_tree
  test_generated_scripts
  test_zero_diff
  test_machinery
  test_content_and_runtime
  test_claude_md
  test_version_stamp
  test_refusals
  test_task_system
  test_workspace_plan
  test_status_subsystem
  test_aggregation
  test_repo_verbs
  test_daily_routine
  test_pull_trigger
  test_commit_kernel
  test_kernel_opt_out
  test_claude_pipeline
  test_guide_and_skill
  test_optional_extras
  test_living_readme
  test_pending_sweep
  test_routine_registration
  test_routine_sync
  test_per_repo_replan
  test_run_directory
  test_parent_instructions
  test_worktree_verbs
  test_start_work
  test_turn_end_state
  test_run_status_and_reply
  test_run_end
  test_on_main_and_merge
  test_watch_view
  test_turn_env
  test_push_alert
  test_open_limit
  test_throttled
  test_local_remote
  test_github_remote
  test_live_start_work

  # Keep the generated workspaces when anything failed: they ARE the evidence,
  # and wiping them forces a local reproduction to see what went wrong (in CI,
  # where reproducing is expensive, they get uploaded as an artifact).
  if [ "$KEEP" -eq 1 ] || [ "$FAIL" -gt 0 ]; then
    printf "\n${D}sandbox kept at %s${X}\n" "$SANDBOX"
  else
    rm -rf "$SANDBOX"; mkdir -p "$SANDBOX"
  fi

  printf "\n${B}%d passed, %d failed, %d skipped${X}\n" "$PASS" "$FAIL" "$SKIP"
  [ "$FAIL" -eq 0 ]
}

main