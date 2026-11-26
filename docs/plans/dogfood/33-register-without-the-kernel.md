# 33 — register a repo without injecting the commit kernel

Status: **built 2026-11-26, awaiting review** — code, docs and tests landed,
plus the `make kernel-opt-out` / `kernel-opt-in` targets the user asked for the
same day; 430 assertions pass. Not closed: the user reviews first. Filed from
a `dev-workspace` leader hand-over. **On close, graduate decision 1 into
`DESIGN.md`** — see **Decisions**.

## The defect

The owner's rule is that every repo inside a workspace folder is registered.
`add-repo.py` always injects the commit kernel into the child's `CLAUDE.md`, and
no verb can skip it. Some repos must not get the kernel:

- **Generated brains** (`second-brain`, `second-brain-test`,
  `second-brain-encrypt` in `brain-workspace`). `second-brain-devkit`
  generates their `CLAUDE.md`. In `second-brain-test`, an injected block also
  spreads into the devkit's golden fixtures. The brains commit through their
  own hook, with their own message format.
- **Test repos**, for example `git-workspace-test`.

These repos may also skip the daily rollup (`mute-repo.py --skip`). That flag
is separate, and this task does not change it.

## Design

- **Field:** `inject_kernel: false` on the repo's `repos.yml` entry. Only the
  verbs write it. An absent field means "inject", so every existing workspace
  behaves as before.
- **Register with the opt-out:** `add-repo.py <url> --no-kernel`. The name
  follows `--no-clone`. On a reconcile it back-fills the field only when the
  field is absent, like every other field.
- **Set or clear on a registered repo:** `inject-kernel.py <name>… --opt-out`
  writes `inject_kernel: false` and does not touch `CLAUDE.md`.
  `inject-kernel.py <name>… --opt-in` writes `inject_kernel: true` and then
  injects. The verb that owns the kernel also owns the switch, the same way
  `routine-registered.py --unset` owns its flag.
  `make kernel-opt-out ARGS="<name>…"` and `make kernel-opt-in ARGS="<name>…"`
  wrap them, so plain `make` lists the switch (user, 2026-11-26).
- **`inject-kernel.py`:** `--all` skips an opted-out repo. `--check` does not
  report it. Naming it explicitly prints that it is opted out and injects
  nothing.
- **`add-repo.py` reconcile** does not run the injection for an opted-out repo.
- **README roster** shows `no kernel` beside an opted-out repo, with the other
  flags (`muted`, `skipped`).

## Decisions

1. **The field graduates into `DESIGN.md` when this task closes** (user,
   2026-11-26). Record the `inject_kernel` field and its rule: an absent field
   means inject, so a workspace that never opted out behaves as before. Do not
   edit `DESIGN.md` before the task closes. Suggested places:
   - §8.6 *Membership verbs* — the field, `add-repo --no-kernel`, and
     `inject-kernel --opt-out` / `--opt-in` with their `make` targets.
   - §10 *Decisions locked* — a new row beside row 15. Row 15 says an absent
     `routine_registered` means outstanding. This row says an absent
     `inject_kernel` means inject. Both rules pick the default that keeps an
     old entry correct.
2. **`make` targets wrap the opt-out flags** (user, 2026-11-26): a `make`
   target documents itself, because plain `make` lists every verb.

## Acceptance

- Each behavior above has an assertion in `tests/run-tests.sh`.
- A workspace with no `inject_kernel` field behaves exactly as before.
- `.workspace/status-guide.md` and the README repo-verbs section describe the
  field and the flags.
- Full suite passes.

## Out of scope

- Removing a kernel that is already injected. `--opt-out` leaves the block in
  place; delete it by hand inside the child if you want it gone.
- Any change to `mute-repo.py --skip`.
- Running any verb in a real workspace.
