# Runtime spike scorecard (ADR-0003)

Two variants implement the same contract ([`docs/cli-contract.md`](../cli-contract.md)) and run
the same suite (`COS_BIN=… just acceptance`). Spike code is throwaway and lives only on its branch;
this page and ADR-0003 are what `main` keeps.

| Variant | Branch | Stack |
| :-- | :-- | :-- |
| Elixir | `spike/elixir` | OTP release, Ecto + SQLite, Oban Lite + Cron, Bandit + Plug, an MCP library, Jido 2.4.x for the agent step |
| Effect | `spike/effect` | Bun, Effect 4 SQL on SQLite, Schedule ticks (plus an `effect/workflow` trial), HttpApi, Effect MCP, Schema |

## Rules

- **Timebox:** about one working day per variant. Stop at the box and score what exists. (For the
  2026-12-17 run the owner lifted the timebox: keep going until all 46 pass.)
- **Same contract, no special cases.** A variant that needs a contract change proposes it here;
  the change applies to both or neither.
- **Measured, not felt.** Every score cites a command output, a file, or a count.
- **Agent ergonomics count.** Most code here is written by agents; record how often generated code
  needed correcting, and why.

## Criteria

Weights sum to 100. Score each 1 (poor) to 5 (excellent); weighted total = Σ weight × score / 5.
The definitions for criteria 3, 4, 8 and 9, including their bands, were set on 2026-12-17, after
the measurements and after an independent review found that the first scoring had counted the two
variants on different bases.

| # | Criterion | Weight | How it is measured |
| :-- | :-- | --: | :-- |
| 1 | Acceptance pass rate | 25 | `just acceptance` passing / 46 |
| 2 | Crash and resume | 15 | The kill -9 test, run 20 times in a loop: passes / 20 |
| 3 | Dependency stability | 15 | Lockfile packages on the runtime path with no stability promise for the parts used (a 0.x version, or modules tagged unstable): 0 → 5, 1–2 → 4, 3–5 → 3, 6–9 → 2, 10+ → 1 |
| 4 | Agent ergonomics | 15 | Code errors that reached a run (compile, typecheck or test failure), not counting ones the agent caught first: 0–2 → 5, 3–5 → 4, 6–9 → 3, 10+ → 2 |
| 5 | Size and clarity | 10 | Non-test lines of code; the core's `decide`/`transition` readable on their own |
| 6 | CLI cold start | 5 | Median of `hyperfine --runs 20 "cos domains"` (run with 30, head to head) |
| 7 | Packaging for launchd | 5 | Steps from clean checkout to a single runnable artefact; artefact size |
| 8 | MCP and REST effort | 5 | Lines of code on the two surfaces: up to 150 → 5, 151–200 → 4, 201–300 → 3, 301–400 → 2, over 400 → 1 |
| 9 | Fit for later work | 5 | How naturally real domains (mail, calendars, files) and supervision would grow from it. No count exists yet, so both score 4 (neutral) |

## Results

Measured 2026-12-17 on one laptop (arm64). Load average was 11 to 28 throughout, from unrelated
work, so absolute times are pessimistic. Both variants were measured under the same load, with
runs interleaved. Branches: `spike/elixir` ([#3](https://github.com/cchalc/chief-of-staff/pull/3))
and `spike/effect` ([#2](https://github.com/cchalc/chief-of-staff/pull/2)), both draft and never
merged. Each variant's `spikes/<variant>/NOTES.md` holds its build steps, dependency list and
agent log.

| # | Criterion | Weight | Elixir | Effect | Evidence |
| :-- | :-- | --: | :-- | :-- | :-- |
| 1 | Acceptance pass rate | 25 | 5 | 5 | Five interleaved full runs each: Elixir 5 × 46/46, Effect 5 × 46/46. While it was being built, Elixir once failed the concurrent-tick test (45/46) under load; it passed in every later run. A full run takes about 4 minutes for Elixir and about 1 for Effect |
| 2 | Crash and resume | 15 | 5 | 5 | The kill -9 test, 20 consecutive runs: Elixir 20/20, Effect 20/20 |
| 3 | Dependency stability | 15 | 2 | 3 | Elixir: 9 of 34 packages are 0.x: five on the core path (`ecto_sqlite3` 0.27, `exqlite` 0.44, `ex_json_schema` 0.11, `yamerl` 0.10, `websock` 0.5) and four under Jido at the agent step (`zoi`, `splode`, `time_zone_info`, `multigraph`). Two build-only 0.x packages are not counted. Effect: 3 of 17 packages (`effect`, `@effect/sql-sqlite-bun`, `@effect/platform-bun`) host the 11 unstable module imports, covering the HTTP server, HttpApi, the MCP server and the SQLite driver. No 0.x packages |
| 4 | Agent ergonomics | 15 | 4 | 3 | Code errors that reached a run: Elixir 3 (a module attribute held functions, Logger wrote to stdout, SQLite pool lock), Effect 9, 3 of them stale Effect 3 habits. Caught by the agent first, not counted: Elixir 3, Effect 2. From launch (00:23) to the final report: Effect 39 minutes, Elixir 68 (Elixir also wrote 12 unit tests; neither recorded when it first reached 46/46) |
| 5 | Size and clarity | 10 | 3 | 4 | Non-test code: Elixir 2,188 lines (`lib/`), Effect 1,490 lines (`src/`). Both cores are pure `decide`/`transition`/fold with no I/O; only Elixir's has unit tests |
| 6 | CLI cold start | 5 | 2 | 5 | `hyperfine --warmup 3 --runs 30`, `cos domains`, run head to head: Elixir median 824 ms (min 369), Effect median 149 ms (min 97) (hyperfine summary medians). An earlier 20-run pass in each variant's measurement gave means of 969 ms and 215 ms |
| 7 | Packaging for launchd | 5 | 4 | 5 | Elixir: `MIX_ENV=prod mix release` gives a 32 MB self-contained release, plus a 12-line launcher script. Effect: `bun build --compile` gives one 86 MB executable |
| 8 | MCP and REST effort | 5 | 3 | 4 | Elixir: 223 lines (hand-rolled MCP `mcp.ex` 152, chosen over the Elixir MCP libraries; Bandit + Plug `rest.ex` 71). Effect: 159 lines (library MCP server `mcp.ts` 86; HttpApi in `daemon.ts` lines 14–86, 73), on unstable modules |
| 9 | Fit for later work | 5 | 4 | 4 | Neutral; see the criterion. For: OTP supervision and Oban durable jobs suit long-lived watchers. For TypeScript: the larger integration ecosystem. Against Effect: its durable-execution path (`effect/workflow` with `effect/cluster`) is unstable, and the trial used only the non-durable in-memory engine |
| | **Weighted total** (Σ weight × score / 5) | 100 | **77** | **84** | |

## Findings beyond the criteria

- **Durability came from the design, not the runtime.** Both variants pass the crash and lease
  tests because of the append-only event log and lease (ADR-0002) and the unique completion index
  (`events_once` in `schemas/store.sql`, required by `docs/cli-contract.md`). Elixir uses Oban
  only to fire ticks on a schedule; Effect uses an in-process `Schedule`. Neither needed a
  workflow engine.
- **One fail-open reading, found by probing both binaries on cases the suite does not cover:**
  `cos kill off --as stranger`, where `stranger` is in no pack's `approvers`. Elixir refuses it
  (exit 6). Effect allows it (exit 0), so any made-up human id can lift a kill. The contract defines
  a human id as an approver, so Elixir's reading is the correct one. This is a gap in the suite,
  and a defect the Effect code must fix before it is kept.
- **Readings that differ where the contract is silent** (same probe):

  | Case | Elixir | Effect |
  | :-- | :-- | :-- |
  | Actor recorded for an MCP intake | `human:cli` | `agent:mcp` |
  | Actor on `item.done` after an approval | `human:owner` | `system` |

  Both exit 2 on an unparseable `--payload`.
- **Contract issues** both agents raised, with the reading each chose: when shadow mode
  suppresses `tick.completed` for a domain or item scope; that `status`, `events` and `gate` load
  packs, so a bad pack exits 7 for them too; the REST error codes; that a non-directory
  `COS_DOMAIN_PATHS` entry exits 7; and that `COS_TICK_INTERVAL_MS` grows the `ticks` stream on
  every interval. The suite was not changed during the spike.
- **Lockfile hygiene:** the Effect variant's `bun.lock` was resolved through a non-public registry
  mirror, then rewritten to public registry URLs (integrity hashes unchanged). Only
  `registry.npmjs.org` appears in it. Re-resolve it from a public network before depending on it.

## What would change the result

- **How dependency stability is counted.** Counting Effect's 11 unstable modules instead of its 3
  packages scores Effect 1 there: Effect 78, Elixir 77. Leaving out the four packages that only
  Jido pulls in scores Elixir 3: Effect 84, Elixir 80.
- **Cold start (a projection, not a measurement).** A thin client (`cos` talking to the running
  daemon instead of booting the BEAM per call) might make Elixir's cold start competitive. If it
  scored 5 on criterion 6, Elixir would reach 80. The thin client is not built or measured.
- **Criterion 9.** It is the only criterion that would favour Elixir on judgment. Scoring Elixir 5
  and Effect 3 there gives Effect 83, Elixir 78.
- **Combined, on one basis.** Elixir leads only when several of these go its way at once, and then
  by one point. With packages counted for both, the four Jido-only packages left out, the projected
  thin client at 5, and criterion 9 at 5 for Elixir and 3 for Effect, Elixir scores 84 and Effect
  83.
- **Effect's unstable modules going stable** raises Effect's criterion 3 to 4 or 5.
