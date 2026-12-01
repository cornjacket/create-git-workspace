# Turn-output fixtures (`dispatch` 014, decision 35)

Each file is the stdout of one `claude -p --output-format json` turn. Suite
section `8z5` feeds them to `run-turn.py` through a stub `claude`.

- `limit-*.json` copy the shape that Claude Code 2.1.332 writes when the usage
  limit ends a turn. Decision 35 in `docs/plans/dispatch/PLAN.md` quotes the
  code they come from. No real limit hit was available to copy.
- `api-error-*.json` and `clean-quotes-limit.json` are negative cases. Their
  texts are made up. They only need to be errors (or a clean turn) that are
  not the usage limit.
