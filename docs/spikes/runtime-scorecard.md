# Runtime spike scorecard (ADR-0003)

Two variants implement the same contract ([`docs/cli-contract.md`](../cli-contract.md)) and run
the same suite (`COS_BIN=… just acceptance`). Spike code is throwaway and lives only on its branch;
this page and ADR-0003 are what `main` keeps.

| Variant | Branch | Stack |
| :-- | :-- | :-- |
| Elixir | `spike/elixir` | OTP release, Ecto + SQLite, Oban Lite + Cron, Bandit + Plug, an MCP library, Jido 2.4.x for the agent step |
| Effect | `spike/effect` | Bun, Effect 4 SQL on SQLite, Schedule ticks (plus an `effect/workflow` trial), HttpApi, Effect MCP, Schema |

## Rules

- **Timebox:** about one working day per variant. Stop at the box and score what exists.
- **Same contract, no special cases.** A variant that needs a contract change proposes it here;
  the change applies to both or neither.
- **Measured, not felt.** Every score cites a command output, a file, or a count.
- **Agent ergonomics count.** Most code here is written by agents; record how often generated code
  needed correcting, and why.

## Criteria

Weights sum to 100. Score each 1 (poor) to 5 (excellent); weighted total = Σ weight × score / 5.

| # | Criterion | Weight | How it is measured |
| :-- | :-- | --: | :-- |
| 1 | Acceptance pass rate | 25 | `just acceptance` passing / 46 |
| 2 | Crash and resume | 15 | The kill -9 test, run 20 times in a loop: passes / 20 |
| 3 | Dependency stability | 15 | Count of beta, unstable or pre-1.0 modules on the critical path |
| 4 | Agent ergonomics | 15 | Generated changes that needed a human or second-agent correction, and their causes |
| 5 | Size and clarity | 10 | Non-test lines of code; the core's `decide`/`transition` readable on their own |
| 6 | CLI cold start | 5 | Median of `hyperfine --runs 20 "cos domains"` |
| 7 | Packaging for launchd | 5 | Steps from clean checkout to a single runnable artefact; artefact size |
| 8 | MCP and REST effort | 5 | Lines and hours spent on the two surfaces |
| 9 | Fit for later work | 5 | How naturally real domains (mail, calendars, files) and supervision would grow from it |

## Results

| # | Criterion | Elixir | Effect | Evidence |
| :-- | :-- | :-- | :-- | :-- |
| 1 | Acceptance pass rate | | | |
| 2 | Crash and resume | | | |
| 3 | Dependency stability | | | |
| 4 | Agent ergonomics | | | |
| 5 | Size and clarity | | | |
| 6 | CLI cold start | | | |
| 7 | Packaging for launchd | | | |
| 8 | MCP and REST effort | | | |
| 9 | Fit for later work | | | |
| | **Weighted total** | | | |

## Notes

Observations that do not fit a row: surprises, contract ambiguities found, and anything the
winner must fix before it merges.
