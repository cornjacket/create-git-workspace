# vendor/

Third-party generator machinery copied in verbatim, so a fresh clone of
`create-git-workspace` can stamp a fully task-tracked workspace with nothing
external to fetch. Self-containment over DRY — the cookiecutter trade.

## `create-project-system/`

Installs the Markdown task-system into a target repo. `setup.sh` runs it against
every new workspace (`--tasks-dir .workspace/project/tasks --with-skill
--with-status --inject-claude-md`, see `install_task_system` in
`lib/generator.sh`)
unless `--no-tasks`; `update.sh` re-runs it to upgrade the installed machinery.

| | |
|---|---|
| **Source** | `github.com/cornjacket/create-project-system` |
| **Vendored at** | `v0.3.0` (`a884734bb535bcec2640883a538b4f46ef4a737a`) |
| **Vendored on** | 2026-11-28 |
| **What is copied** | `generate.sh` + `src/` + `VERSION` — nothing else |

### Why only those three

The upstream repo is *itself* a tracked repo: it carries `daily-plan.md`,
`.claude/hooks/`, `.github/`, `tests/`, `tasks/`, and an `ai-project-status`
CLAUDE.md block. None of that is generator machinery — it is upstream's own
project-status instrumentation. The vendored copy *installs* task-systems; it is
not a tracked repo itself, so it carries no instrumentation. Copying it in would
mean a workspace's generator directory pretending to be a project.

`VERSION` is machinery from v0.3.0 on. `generate.sh` reads it to stamp
`GENERATOR_VERSION` into each install's `task-config.sh`, and exits if it is
missing.

### Boundary — what this does NOT provide

`create-project-system` injects a **task-capture** kernel (`task-system:begin`)
and installs `tasks/`. The **commit-telemetry** kernel (`ai-project-status:begin`),
daily-plan discipline, and aggregation belong to this repo's status subsystem
(project-status lineage). The two CLAUDE.md blocks are distinct and do not
overlap. Likewise `project/status/` (hand-written narrative reports for
status-review meetings) is *not* the top-level `summary.md` (the automated git
telemetry rollup).

### Re-vendoring

```bash
./tools/revendor.sh                 # from a sibling ../create-project-system
./tools/revendor.sh /path/to/repo   # or an explicit checkout
```

It refuses a dirty source checkout, replaces `generate.sh` + `src/` + `VERSION` wholesale,
and rewrites the stamp above. Review the diff, run `./tests/run-tests.sh`, and
commit. A vendored copy can lag upstream; that is the accepted cost.

To pin a tag while the upstream working tree is past it, export the tag instead
(this is how `v0.3.0` was vendored):

```bash
rm -rf vendor/create-project-system && mkdir -p vendor/create-project-system
git -C ../create-project-system archive <tag> generate.sh src VERSION \
  | tar -x -C vendor/create-project-system
```

Then update the stamp above by hand.
