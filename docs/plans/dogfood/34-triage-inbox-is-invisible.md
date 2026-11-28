# 34 — nothing tells the leader that the triage inbox has a new item

Status: **filed 2026-11-28** — not started. The design below is the owner's
(decided 2026-11-28). This task records it and its open questions. It does not
build anything.

## The defect

A new item can land in the workspace's triage inbox,
`.workspace/project/tasks/main/inbox/`, and nothing reports it.

- `make status` reports only git state for each managed checkout.
- The daily rollup reports only child repos. It does not read the workspace's
  own task system.
- The managed `CLAUDE.md` block does not tell the leader to look at the inbox.

So an item stays in the inbox until someone opens the folder by hand.
`DESIGN.md` §8.7 makes the workspace task system a triage area, so an item that
nobody sees is an item that nobody triages.

## The owner's design (2026-11-28)

1. **A `make triage` verb** in the generated workspace machinery. It lists the
   workspace's triage inbox and marks which items are new.
2. **The managed `CLAUDE.md` block** in every generated workspace tells the
   leader to run `make triage`.
3. **The daily rollup** reads the triage inbox and reports new items.
4. **Roll out** the change to the existing workspaces with `update.sh`.

## Subtasks

Each subtask is a separate unit of work. The suggested order is `34.1` first,
because `34.2` and `34.3` both use its definition of "new".

### 34.1 — the `make triage` verb

- Add a `triage` target to `template/Makefile`, with a `##` help line, so plain
  `make` lists it.
- The verb lists every item in `.workspace/project/tasks/main/inbox/` and marks
  the items that are new.
- The verb writes nothing to child repos.
- Add assertions to `tests/run-tests.sh`. Describe the verb in
  `.workspace/status-guide.md` and the README.

### 34.2 — the managed `CLAUDE.md` block tells the leader to run it

- Add an instruction to the managed block in `template/CLAUDE.md`.
- **Proposed trigger (not decided):** run `make triage` at the start of each
  leader session, and report new items before other work. See open question 4.
- The instruction is for the leader only. A child session must not act on it
  (see open question 6).

### 34.3 — the daily rollup reports new triage items

- The daily rollup reads the triage inbox and reports the new items.
- It uses the same definition of "new" as `34.1`.
- Add assertions for an empty inbox, an inbox with only old items, and an inbox
  with new items.

### 34.4 — roll out to the existing workspaces

- Run `update.sh` against `dev-workspace`, `brain-workspace` and
  `personal-workspace`.
- In each workspace, check that `make triage` runs and that the managed
  `CLAUDE.md` block carries the new instruction.
- Each workspace commits its own update. Tag every command and commit with
  `[<workspace>]`, as this repo's `CLAUDE.md` requires.

## Open questions

Do not answer these in this task. Move each one to **Decisions**, with the
reason, when the owner settles it.

1. **What does "new" mean?** Candidates: added since the last `make triage` run;
   added since a fixed date; or not yet read by the leader. The answer decides
   whether "new" needs stored state at all.
2. **Where does that state live, if it needs any?** For example
   `.workspace/state/`, which already holds the daily run's commit window. Is
   it tracked or ignored? If tracked, two developers on one workspace share one
   "last seen" mark. If ignored, the cloud rollup cannot see it.
3. **Does running `make triage` change what is new?** If the verb advances a
   "last seen" mark, a second run shows nothing new. Then the leader and the
   daily rollup can disagree about the same item.
4. **When does the leader run `make triage`?** At session start, before each
   dispatch, on a schedule, or only when the user asks? The proposal in `34.2`
   is session start.
5. **Can the daily rollup read the inbox?** The rollup runs as a cloud routine
   over the repos in its `sources`. Check whether the workspace repo itself is
   in `sources`, and whether the rollup prompt can read `.workspace/project/`.
6. **How does the instruction reach only the leader?** Task `32` keeps child
   sessions from loading the instruction files above them. Confirm that this
   also covers child sessions started before `32` lands, and tabs the user opens
   in a child by hand.
7. **How does this relate to `proposals`?** `proposals` decision 3 says the
   triage area holds only accepted workspace tasks once proposals exist, and its
   open question 8 asks what happens to items already there. If that holds, is
   the inbox still the right thing to watch, or does `make triage` also need to
   list proposals?
8. **How does this relate to `dispatch` `011`?** The status dashboard shows one
   line per agent. Should the dashboard also show the count of new triage
   items, or does `make triage` stay separate?
9. **What counts as an item?** Only task files that the vendored task system
   writes, or every file in the inbox folder? Does "new" also cover an item that
   moved back into the inbox from another status folder?
10. **Should `make status` also show a count?** The owner's design names
    `make triage` and the rollup, not `make status`. Confirm that `make status`
    stays git-only.

## Decisions

None yet.

## Acceptance

- `make triage` lists the inbox and marks new items, by the definition the
  owner chooses for open question 1.
- The managed `CLAUDE.md` block tells the leader when to run `make triage`.
- The daily rollup reports new triage items, and reports an empty inbox
  plainly.
- `tests/run-tests.sh` covers each behavior, and the full suite passes.
- `dev-workspace`, `brain-workspace` and `personal-workspace` all carry the
  change through `update.sh`.

## Out of scope

- Triaging the items: moving, accepting or closing them. This task only makes
  new items visible.
- Changes to the vendored `create-project-system`.
- Any change to the `proposals` folder or its verbs.
