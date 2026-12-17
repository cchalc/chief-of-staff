# Effect 4 on Bun: spike notes

Throwaway spike for ADR-0003. The contract is `docs/cli-contract.md`; the suite is
`tests/acceptance/`. Nothing here is meant to merge.

## Build and run

From the repository root (the worktree root), with the devenv shell loaded:

```sh
cd spikes/effect
bun install                      # uses bun.lock (see "Lockfile" below)
bun run typecheck                # tsc, strict
bun run build                    # bun build --compile -> dist/cos (gitignored)
cd ../..
COS_BIN=$PWD/spikes/effect/dist/cos just acceptance
```

`COS_BIN` is `<repo root>/spikes/effect/dist/cos`. It is a single self-contained binary. The
schema (`schemas/domain-pack.schema.json`) and the DDL (`schemas/store.sql`) are embedded at build
time, so the binary does not read them at run time. Packs still load from `COS_DOMAIN_PATHS`.

Development without a build: `bun run dev domains` (from `spikes/effect`, with
`COS_DOMAIN_PATHS=../../domains`).

## Result

- Acceptance: 46 of 46 pass (`COS_BIN=$PWD/spikes/effect/dist/cos just acceptance`, exit 0).
- Kill -9 test (`bats tests/acceptance/daemon.bats -f "killed mid-step"`): 20 of 20 passes in a row,
  and 5 of 5 in an earlier run.

## Layout

| File | Role |
| :-- | :-- |
| `src/core.ts` | Pure: hash chain, fold and transition, `decide`, control rules, pack structure checks, prompt rendering |
| `src/store.ts` | Event store on Effect SQL (`@effect/sql-sqlite-bun`) over the repo's `store.sql`; leases; controls |
| `src/packs.ts` | Pack loading: YAML, the repo's JSON Schema through ajv 2020, runtime structure checks, cron |
| `src/ops.ts` | Operations shared by the CLI, REST and MCP shells |
| `src/tick.ts` | The tick: controls first, then lease with heartbeat, then `decide` per item |
| `src/cli.ts`, `src/main.ts` | Argument parsing; one JSON object on stdout or a JSON error on stderr; exit codes |
| `src/daemon.ts` | REST (`HttpApi` on `BunHttpServer`, 127.0.0.1), cron loops, interval ticks |
| `src/mcp.ts` | MCP over stdio (`effect/ai` `McpServer`), six tools |
| `src/model.ts` | `ModelProvider` port; only the `fake` provider exists |
| `trials/workflow-station.ts` | Time-boxed `effect/workflow` trial (not part of the binary) |

## Dependencies and stability

| Package | Version | Stability (from the package's own `@stability` tags) | Used for |
| :-- | :-- | :-- | :-- |
| `effect` | 4.2.1 | Core modules stable (`Effect`, `Layer`, `Schema`, `Schedule`, `Cron`, `Context`, `Clock`, `Ref`); `effect/http`, `effect/http-api`, `effect/ai` (MCP, Tool, Toolkit, McpProtocol) and `effect/workflow` are **unstable** | Everything |
| `@effect/sql-sqlite-bun` | 4.2.1 | **unstable** | SQLite via Effect SQL on `bun:sqlite` |
| `@effect/platform-bun` | 4.2.1 | `BunHttpServer` and `BunServices` **unstable** | HTTP server, stdio |
| `ajv` | 8.20.0 | stable (npm: 8.x) | Intake and pack JSON Schema (`ajv/dist/2020`) |
| `yaml` | 2.9.1 | stable | Reading `domain.yaml` |
| `@types/bun`, `typescript` | 1.4.5, 5.x | dev only | Typecheck |
| Bun (devenv) | 1.4.5 | runtime and compiler | `bun build --compile` |

Unstable modules on the critical path: HttpApi and HttpRouter (4 modules), McpServer, Tool, Toolkit
and McpProtocol (4), Effect SQL and its SQLite driver (2), and the Bun HTTP server (1). Total
unstable imports on the critical path: 11. Stable on the critical path: Effect, Layer, Schema,
Schedule, Cron, Context, Clock, Ref, ajv, yaml.

### Lockfile

The build machine's package manager is configured to a private npm proxy, and the public registry was
unreachable from it (HTTP 000), so `bun.lock` was resolved through the proxy. Its tarball hosts were
then rewritten to `registry.npmjs.org`. The paths are the same, and the `sha512` integrity hashes
are unchanged. Nothing was re-resolved against the public registry. Anyone reinstalling should
expect `bun install` to verify the integrity hashes against the public tarballs.

## Surfaces: timing

Wall-clock times are from file and commit timestamps on the build machine (local time, 2026-12-17),
not from a stopwatch.

| Surface | Window | Outcome |
| :-- | :-- | :-- |
| Repo reading, Effect 4 API check | about 00:24 to 00:33 | Packages and module layout checked in `node_modules` before writing code |
| Core and store (`core`, `store`, `packs`) | 00:33 to 00:40 | Typechecks; first CLI smoke passed |
| CLI (`ops`, `tick`, `cli`, `main`), flow, controls, integrity | 00:40 to 00:46 | 38 of 38 of those tests pass after one store-ordering fix |
| Daemon, REST, cron, kill -9 | 00:46 to 00:52 | 4 of 4 daemon tests pass |
| MCP | 00:48 to 00:52 | 4 of 4 MCP tests pass after three fixes |
| Workflow trial | about 00:55 | Ran; in-memory only (see below) |
| Verification, NOTES, PR | 00:55 onward | Kill -9 runs, cold start, `just check` |

## Scheduling and workflow

- **Ticks.** The daemon sleeps to each cron fire time with `Cron.sequence`, and runs an interval loop
  when `COS_TICK_INTERVAL_MS` is set. A heartbeat fiber renews the lease every TTL/3 (about 666 ms at
  the test TTL of 2 s). If a renewal fails, the tick stops before its next action with exit 5.
- **Crash recovery.** An open `station.started` (no `completed` or `failed`) seen by a tick that
  holds the lease is abandoned: `station.abandoned` is appended, then attempt n+1 runs. The unique
  index on `(item_id, station, type)` stops a second completion.
- **`effect/workflow` trial** (`trials/workflow-station.ts`). One station as a `Workflow` with an
  idempotency key of `item:station`, on `WorkflowEngine.layerMemory`. Two executions with the same
  key ran the handler once (`handlerCalls: 1`). That shows deduplication in one process. It does
  not show durability across a `kill -9`: the only engine shipped in `effect/workflow` is in memory.
  Durable execution in v4 goes through `effect/cluster` (`ClusterWorkflowEngine` with SQL message
  storage), which is a larger surface than this spike's time box allowed. The tick uses its own
  lease and event log instead.

## Agent-ergonomics log

Every row is one time generated code, config or process needed correction. Counted from this
session.

| # | Kind | What happened | Cause |
| :-- | :-- | :-- | :-- |
| 1 | Typecheck | `Layer.die` does not exist in v4 | Stale API knowledge (Effect 3 habit) |
| 2 | Typecheck | `SqlClient["Service"]` as a type | Stale API knowledge (Effect 3 habit) |
| 3 | Typecheck | `Effect.sleep` given a template string (needs a number or Duration) | Wrong input type |
| 4 | Typecheck | Generic helper dropped its requirement parameter, so `Store` leaked into `never` | Type-level mistake |
| 5 | Typecheck | MCP handlers needed `Store`, which the tool layer does not declare | Requirements not provided; fixed with `Effect.provideContext` |
| 6 | Typecheck | Union of daemon and MCP effects did not match the provide overload | Type-level mistake; fixed with an explicit type |
| 7 | Test | Store opened SQLite before creating `COS_HOME`: all 38 CLI-side tests failed | Layer construction order (a logic bug) |
| 8 | Test | `Tool.make` with `Schema.Struct({})` is rejected at registration (4 MCP tests failed) | Stale API knowledge; the correct form is `Tool.EmptyParams` |
| 9 | Test | Stdin closing (`onStdinEnd: "interrupt"`) ended the server by interruption, which printed a defect and exited non-zero (4 MCP tests failed) | Interruption semantics not checked before writing the exit path; fixed by classifying interruption as a clean stop |
| 10 | Review | `throw` inside `Effect.gen` would have turned usage errors into defects (exit 1 instead of 2). Caught on re-reading, before any test ran | Effect 3 habit |
| 11 | Review | `HttpRouter.serve` logs a listen line to stdout by default, which would break "stdout is one JSON object". Caught by reading the source | Default not checked |
| 12 | Process | The repo's commit-msg hook rejected four commits: headers over 50 characters and a body line over 72 | Message format written without checking the hook's limits |
| 13 | Process | The first commit took in every staged file because `git add` ran before the failed commit | Batching git commands without checking the index |
| 14 | Process | `bun.lock` recorded the build machine's private npm proxy host, which the leak scan flagged as a private term | Shared package-manager config leaked into a tracked file; fixed by rewriting the tarball host (see Lockfile) |
| 15 | Process | `sed -i` without a backup suffix (BSD sed on macOS) failed, and a draft of `ops.ts` had a placeholder left in `verifyOp`; rewritten | Tooling assumption (GNU sed); draft not reread |

Summary: 15 events. 11 are generated-code corrections (rows 1 to 11) and 4 are process or tooling
(rows 12 to 15). Code causes: stale or guessed Effect 4 or Effect 3 API (4: rows 1, 2, 8, 10), a wrong
type or missing requirement (4: rows 3 to 6), layer ordering or interruption semantics (2: rows 7, 9),
and a default not checked (1: row 11). Each MCP failure and the 38-test failure came from a single
cause and was fixed in one change.

## Contract issues and decisions

The suite was passed as written; no test was changed. Where the contract is silent or ambiguous, the
choice made is listed here.

1. **Actor for intake from MCP and REST.** The contract says intake records `human:cli`. An MCP
   caller is an agent, so MCP intake records `agent:mcp`. REST intake records `human:cli`, the
   literal reading. Both are open questions for the owner.
2. **Packs and `cos status`.** Folding an item needs its pack's transitions, so `status`, `events`
   and `gate` load packs. A bad pack therefore exits 7 for them too. `events` and `verify` only need
   the event store, but they load packs in this build for consistency. Open: should `status` work
   with a broken pack?
3. **Shadow and `tick.completed`.** The contract says shadow appends no events, not even
   `tick.completed`. This build appends `tick.completed` only when every pack in scope is shadow
   after global and pack-level controls. A domain or item level shadow still gets `planned` steps
   and a `tick.completed`. The literal reading is per tick, which is what I took.
4. **Kill and mode without healthy packs.** Kill is always accepted. For mode, an agent's baseline
   with no packs is `shadow`, so an agent can only tighten. This keeps the control path fail-closed.
5. **Agent may not relax a mode.** Compared to the effective mode at the target scope: the pack
   default, made stricter by existing rows. Contract says "not relax" without a baseline.
6. **Gate refusals.** Both an agent and a human who is not an approver get a `gate.refused` event
   and exit 6. The contract names the event for agents; the stranger case follows the same rule.
7. **Actors for automatic events.** `item.done`, `item.rejected`, `item.failed`, `station.*` and
   `gate.opened` record `system`. Gate answers record the answering actor.
8. **Tick step results.** `gate_opened` when a tick reaches a gate; `done` and `rejected` as separate
   steps after the completing station. The contract lists the values but not the sequence.
9. **Failed station and the cap.** A failed station is not retried in the same tick. The cap is
   checked straight after the failure, so the tick that exhausts the cap appends `item.failed`.
10. **REST error mapping.** Not in the contract: not_found is 404, invalid or usage is 422, and
    anything else is 500. Error bodies are `{"_tag", "error": {"code", "message"}}`.
11. **`COS_DOMAIN_PATHS` entry that is not a directory** exits 7, as a pack that cannot load.
12. **`COS_TICK_INTERVAL_MS`** writes a `tick.completed` event for every interval tick. That is the
    contract's wording, but it grows the `ticks` stream quickly at 200 ms.

## Deviations from the brief

- **Packs are validated with ajv, not Effect Schema.** The contract makes
  `domain-pack.schema.json` authoritative, so the same file is embedded and checked. Effect Schema
  covers the error types, the MCP tool parameters and the REST shapes.
- **Clock** is Effect's built-in `Clock` service, not a custom one.
- **SQLite** is Effect's SQL client on `bun:sqlite`, which the brief asked for. The DDL is applied in
  statements split on semicolons, because the driver runs one statement at a time. The file itself
  is unchanged.
- **No wrapper script.** `COS_BIN` is the compiled binary.

## Not done or not verified

- Durable execution across a process crash is covered by the lease and the event log only. No
  cluster or durable workflow engine was tried beyond the in-memory trial.
- `log` mode is implemented for script stations with `external: true`; no acceptance test covers it.
  `script` stations (`Bun.spawn`, timeout, kill on interruption) are implemented and untested.
- A lease lost mid-tick (heartbeat renewal fails) stops the tick, but no test exercises it.
- The REST error body shape and status mapping are my choice, not contract text, and nothing tests
  them.
- Binary size is 85.8 MB (`bun build --compile --minify`); no further size pass was tried.
- `hyperfine` is not installed, so cold start is a Python timing loop over `cos domains`. Two batches
  of 15 runs: medians 118 ms and 170 ms (minimums 98 ms and 108 ms). The scorecard asks for
  hyperfine with 20 runs; not run.
- `just check` is green on this branch. `just lint` covers `scripts/*.sh` and domain packs only, so the
  TypeScript is checked by `bun run typecheck` alone.

## Size

- Source: 1,707 lines in `src/` (core 368).
- Acceptance tests are unchanged from `main`.
