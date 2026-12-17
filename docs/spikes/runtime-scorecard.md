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

Measured 2026-12-17 on one laptop (arm64). Load average was about 20 throughout, from unrelated
work, so absolute times are pessimistic. Both variants were measured under the same load.
Branches: `spike/elixir` ([#3](https://github.com/cchalc/chief-of-staff/pull/3)) and
`spike/effect` ([#2](https://github.com/cchalc/chief-of-staff/pull/2)), both draft and never
merged. Each variant's `spikes/<variant>/NOTES.md` holds its build steps, dependency list and
agent log.

| # | Criterion | Weight | Elixir | Effect | Evidence |
| :-- | :-- | --: | :-- | :-- | :-- |
| 1 | Acceptance pass rate | 25 | 5 | 5 | Both 46/46 on independent re-runs. Elixir once failed the concurrent-tick test during its build (45/46 at a load average of about 20), and passed in every later full run |
| 2 | Crash and resume | 15 | 5 | 5 | The kill -9 test, 20 consecutive runs: Elixir 20/20, Effect 20/20 |
| 3 | Dependency stability | 15 | 4 | 2 | Elixir: no beta or unstable modules; three pre-1.0 libraries (`ecto_sqlite3` 0.27, `exqlite` 0.44, `ex_json_schema` 0.11). Effect: about 10 modules tagged unstable on the critical path (HTTP server, HttpApi, MCP server, SQLite driver, Bun platform) |
| 4 | Agent ergonomics | 15 | 4 | 3 | Elixir: 3 code failures reached a run (a module attribute held functions, Logger wrote to stdout, SQLite pool lock), plus 3 rewrites the agent caught before running. Effect: 11 code corrections, 4 of them stale or guessed Effect 4 APIs. Effect reached 46/46 in about 30 minutes, Elixir in about 60 (Elixir also wrote 12 unit tests) |
| 5 | Size and clarity | 10 | 3 | 4 | Non-test code: Elixir 2,188 lines (`lib/`, including a hand-rolled MCP server and pack-graph checks), Effect 1,490 lines (`src/`). Both cores are pure `decide`/`transition`/fold with no I/O; only Elixir's has unit tests |
| 6 | CLI cold start | 5 | 2 | 5 | `hyperfine --warmup 3 --runs 30`, `cos domains`, run head to head: Elixir median 827 ms (min 369), Effect median 150 ms (min 97) |
| 7 | Packaging for launchd | 5 | 4 | 5 | Elixir: `MIX_ENV=prod mix release` gives a 32 MB self-contained release, plus a 12-line launcher script. Effect: `bun build --compile` gives one 86 MB executable |
| 8 | MCP and REST effort | 5 | 3 | 4 | Elixir: Bandit + Plug for REST and a hand-rolled MCP server (152 lines, after reviewing the Elixir MCP libraries). Effect: library MCP server and HttpApi (86-line `mcp.ts`), both unstable modules |
| 9 | Fit for later work | 5 | 5 | 4 | Judgment: OTP supervision and Oban durable jobs suit long-lived watchers (mail, calendar, files) and retries. TypeScript has the larger integration ecosystem, but its durable-execution path (`effect/workflow` with `effect/cluster`) is unstable. The trial used only the in-memory engine, which is not crash-durable; the cluster engine was not tried |
| | **Weighted total** (Σ weight × score / 5) | 100 | **84** | **81** | |

## Findings beyond the criteria

- **Durability came from the design, not the runtime.** Both variants pass the crash and lease
  tests through the ADR-0002 event log, unique completion index and lease. Elixir uses Oban only
  to fire ticks on a schedule; Effect uses an in-process `Schedule`. Neither needed a workflow
  engine.
- **One fail-open reading, found by probing both binaries on cases the suite does not cover:**
  `cos kill off --as stranger`, where `stranger` is in no pack's `approvers`. Elixir refuses it
  (exit 6). Effect allows it (exit 0), so any made-up human id can lift a kill. The contract defines
  a human id as an approver, so Elixir's reading is the correct one. This is a gap in the suite.
- **Other divergent readings** (same probe), all places the contract is silent:

  | Case | Elixir | Effect |
  | :-- | :-- | :-- |
  | Actor recorded for an MCP intake | `human:cli` | `agent:mcp` |
  | Actor on `item.done` after an approval | `human:owner` | `system` |
  | Unparseable `--payload` | exit 2 | exit 2 |

- **Contract issues** both agents raised, with the reading each chose: when shadow mode
  suppresses `tick.completed` for a domain or item scope; that `status`, `events` and `gate` load
  packs, so a bad pack exits 7 for them too; the REST error codes; that a non-directory
  `COS_DOMAIN_PATHS` entry exits 7; and that `COS_TICK_INTERVAL_MS` grows the `ticks` stream on
  every interval. The suite was not changed during the spike.
- **Lockfile hygiene:** the Effect variant's `bun.lock` was resolved through a private registry
  proxy and its tarball hosts rewritten to the public registry (integrity hashes unchanged). Only
  `registry.npmjs.org` appears in it. Re-resolve from a public network before depending on it.

## What would change the result

- If a fast CLI matters most (cold start is weighted 5), Effect wins that row by 5x. For Elixir,
  the fix is a thin client: `cos` talks to the running daemon over the localhost socket instead of
  booting the BEAM per call. That is a contract-neutral change, but it is unbuilt.
- If Effect's HTTP, MCP and SQL modules reach stable, criterion 3 rises to 4 and Effect leads,
  87 to 84.
