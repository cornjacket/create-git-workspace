# 35 — every plan states its next action in one line, and the plan summary shows only the table

Status: **filed 2026-11-28**. Not started. Source: workspace leader triage
`380331`, filed 2026-11-17 from a 2026-08-20 session.

**Goal:** make the daily rollup readable. Every repo's plan states its next
action in one line, and `daily-plan-summary.md` shows only the at-a-glance
table.

## The gap

The **Focus** column of the at-a-glance table shows a status sentence, not a
next action. `template/workspace/scripts/aggregate-plans.py` (`extract_focus`)
takes the first bullet under the plan's "In progress" heading. That line
describes state. Example:

```
**Nothing mid-edit.** Four tasks were *filed* on 08-06 — 25…
```

A reader of that cell does not learn what happens next.

The rest of `daily-plan-summary.md` embeds every plan in full. Task
[`23`](23-rollups-are-unreadable-and-unmeasured.md) measured the length
problem. It does not name the Focus cause above.

## The change

1. **A required `**Next:** <one imperative sentence>` field in every
   `daily-plan.md`.** `aggregate-plans.py` reads only that field for the Focus
   column.
2. **Cut `daily-plan-summary.md` to the at-a-glance table.** Link to each plan
   instead of embedding it.

## Relation to `23`

Related to `23`, but smaller. Deleting the bad part needs no judge: it removes
output, it does not rewrite it. `23` still owns measuring whether the rollups
read well.

**Out:** no code in this task until it is started. Do not change this effort's
parked status or the master plan's order.
