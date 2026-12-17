# Elixir/OTP spike: `cos`

Throwaway spike for [ADR-0003](../../docs/adr/0003-runtime-chosen-by-spike.md). It implements
[`docs/cli-contract.md`](../../docs/cli-contract.md) and must pass the black-box suite in
`tests/acceptance/`. Do not merge. The Effect variant is on its own branch.

## Build and run

Requires the repo's devenv shell (Elixir 1.18, OTP 28). Everything stays under `spikes/elixir/`.

```sh
cd spikes/elixir
MIX_ENV=prod mix release          # writes _build/prod/rel/cos (about 32 MB)
cd ../..                          # repo root
COS_BIN="$PWD/spikes/elixir/bin/cos" just acceptance
cd spikes/elixir && mix test      # pure-core unit tests
```

`COS_BIN` is `spikes/elixir/bin/cos` (absolute path in your checkout). The wrapper resolves paths
relative to itself and `exec`s `_build/prod/rel/cos/bin/cos eval 'Cos.CLI.main()' "$@"`. Using
`exec` keeps the BEAM's PID, so `kill -9` and SIGTERM reach the runtime itself (the daemon tests
depend on this). The release is one BEAM VM; `daemon` and `mcp` run in that same VM.

## Layout

| Path | What |
| :-- | :-- |
| `lib/cos/core/` | Pure core, no I/O: `hash`, `pack`, `template`, `controls`, `item`, `decide` |
| `lib/cos/store.ex`, `repo.ex`, `oban_repo.ex` | cos.db (embedded `store.sql`) and oban.db |
| `lib/cos/tick.ex`, `lease.ex`, `station.ex` | Tick shell: lease, heartbeat, station runs |
| `lib/cos/agent/model_action.ex` | Jido 2.x action wrapping the ModelProvider port (fake only) |
| `lib/cos/ops.ex` | Operations every surface maps onto (CLI, REST, MCP) |
| `lib/cos/cli.ex`, `lib/cos/boot.ex` | The `cos` command; boots only what the command needs |
| `lib/cos/daemon.ex`, `workers/tick.ex`, `oban_migration.ex` | Oban Lite + Cron, Bandit, ticker |
| `lib/cos/rest.ex`, `lib/cos/mcp.ex` | REST (Plug router) and hand-rolled MCP over stdio |
| `test/cos/core_test.exs` | ExUnit for the pure core (pack graph checks, decide, controls) |

Non-test Elixir: about 2,640 lines. The pure core is about 840 lines, and `decide/3` plus the item
fold are about 150 of them.

## Dependencies (locked versions from `mix.lock`)

| Package | Version | Stability | Role |
| :-- | :-- | :-- | :-- |
| ecto | 3.15.0 | stable (3.x) | Repo behaviour (raw SQL used on top, see below) |
| ecto_sql | 3.15.0 | stable (3.x) | Migrations for Oban's tables |
| ecto_sqlite3 | 0.27.0 | pre-1.0 (0.x) | SQLite adapter, WAL, immediate transactions |
| exqlite | 0.44.0 | pre-1.0 (0.x), NIF | SQLite driver (loads from the release, not an escript) |
| oban | 2.24.3 | stable (2.x) | Cron ticks; `Oban.Engines.Lite`, `Oban.Plugins.Cron` |
| jido | 2.4.0 | stable (2.x line) | Agent-station step only (`Jido.Action`, `Jido.Exec.run/4`) |
| jido_action | 2.4.0 | stable (2.x line) | Pulled by jido |
| jido_signal | 2.3.2 | stable (2.x line) | Pulled by jido; compile warnings from unused paths |
| bandit | 1.16.0 | stable (1.x) | HTTP listener for REST |
| plug | 1.20.6 | stable (1.x) | Router and JSON parsing |
| yaml_elixir | 2.13.1 | 2.x | Pack parsing (yamerl underneath) |
| ex_json_schema | 0.11.5 | pre-1.0 (0.x) | Intake payload validation (draft-4 subset) |
| jason | 1.4.5 | stable (1.x) | JSON |

Beta or unstable modules on the critical path: none. Pre-1.0 on the critical path: ecto_sqlite3,
exqlite, ex_json_schema (3). Jido 3.0.0-beta.3 exists on Hex and was not used; ADR-0003 asks for
2.4.x.

Not used: hermes_mcp (0.14.1, pre-1.0) and anubis_mcp (2.2.0). The MCP surface is six tools over
JSON-RPC lines, so hand-rolling it cost less than a library's setup and lifecycle surface. See
`lib/cos/mcp.ex`.

## Design choices (and why)

- **Store: Ecto repo, raw SQL.** `Cos.Repo` is an Ecto repo on ecto_sqlite3, but every query is
  SQL through `Ecto.Adapters.SQL.query!`. The store is append-only with a hash chain, a partial
  unique index and an upsert lease, which is simpler to write as SQL than as query DSL. Oban needs
  an Ecto repo, so Ecto stays. Transactions are `mode: :immediate`, so prev_hash reads and inserts
  are serialised.
- **One connection per repo (`pool_size: 1`).** With a pool of 4, concurrent connects during WAL
  setup failed with `database is locked` (see the ergonomics log). Acceptable here: the only real
  concurrency is between processes, and SQLite serialises those anyway.
- **oban.db is separate.** Oban's tables live in `$COS_HOME/oban.db` (its own repo), so cos.db
  stays exactly `schemas/store.sql`.
- **Lease heartbeat in an unlinked process.** The heartbeat renews every TTL/3. It is `spawn`ed
  rather than linked, because killing a linked process would kill the tick too.
- **Packaging: a Mix release plus a shell launcher.** Releases include the exqlite NIF. An escript
  cannot load it. The launcher is committed and path-relative. A release is about 32 MB.
- **Stations in the daemon.** Cron fires `Cos.Workers.Tick` per domain (Oban). The lease in cos.db,
  not Oban, decides who ticks, so a CLI tick and a cron tick cannot both run.
- **Boot only what a command needs.** `Cos.Boot` starts ecto_sqlite3 and the repo supervisor for
  every command. Oban and Bandit start only in `daemon`, and Jido only when an agent station runs.

## Cold start

Measured on this machine with `time`, minimum of 8 to 10 runs. Load average was 13 to 23 during
measurement (shared machine), so treat these as floors, not medians:

| Command | Min |
| :-- | --: |
| `erl -noshell -noinput -eval 'halt().'` (bare BEAM) | 246 ms |
| `bin/cos eval 'IO.puts 1'` (release launcher) | 322 ms |
| `cos domains` (final build, 10 runs) | 519 ms (median about 850 ms) |
| `cos status` (final build, 10 runs, opens the store) | 378 ms (median about 900 ms) |

Tried: scheduler flags (`+S 1:1`, `+S 2:2`): no measurable change. Booting all dependency
applications on every CLI call (the first version) added several hundred ms under load; trimmed
to the store base and per-command apps.

The concurrent-tick acceptance test depends on the second CLI process reaching its lease check
within about 2 s of the first tick starting its station. Under heavy machine load it flaked once
in a full run; it passed in isolation and on later full runs.

## Timeline (approximate, local time, from session timestamps)

| Surface | Started | Finished | Notes |
| :-- | :-- | :-- | :-- |
| Worktree, toolchain, Mix project, deps | 00:21 | 00:33 | Hex locked, release smoke test |
| Pure core (hash, pack, controls, fold, decide) | 00:33 | 00:40 | Rewrites before first compile |
| Store, lease, packs, tick, Jido station | 00:35 | 00:53 | Pool fix at the end of this window |
| CLI and ops | 00:40 | 00:54 | Logger routed to stderr |
| Daemon, Oban Lite + Cron, REST | 00:40 | 00:54 | Cron checked separately (below) |
| MCP (hand-rolled) | 00:40 | 00:54 | Exit on stdin close verified |
| Launcher, ExUnit, notes | 01:00 | 01:20 | |

Acceptance history: the first full run had 20+ failures (Logger on stdout, see the log). After
the logger fix and the pool fix it was 45 of 46 (the concurrent-tick flake). After trimming the boot
it was 46 of 46, and the same build was then run again. Final numbers are in "Final verification".

## Agent-ergonomics log

Code I wrote that failed to compile, failed a test, or needed rework. Shell-tooling slips are listed
separately.

1. **Compile error:** a module attribute held anonymous functions (`@tools` in `mcp.ex`). Cause:
   Elixir cannot escape closures into attributes. Fixed by making the tool table a function.
2. **20+ acceptance failures:** Logger wrote to stdout. Cause: a wrong assumption about Elixir
   1.18's default console handler, which corrupts the JSON contract (`jq` parse errors). Fixed with
   `default_handler: [config: [type: :standard_error]]`.
3. **Flaky "database is locked" on intake:** pool of 4 connections raced during WAL setup on
   connect. Cause: concurrent SQLite connects, not a query bug. Fixed with `pool_size: 1`.
4. **Concurrent-tick test flake (once, under load):** a second CLI process reached its lease check
   after the first tick's 2 s station ended. Cause: cold-start time, not logic. Mitigated by
   booting fewer applications; not eliminated.
5. **Self-caught before the first run, rewritten:** `Controls.floor_mode` first assumed a
   broader-scope check that needed the item's domain (rewritten to take pre-filtered rows).
6. **Self-caught before the first run, rewritten:** `Cos.Tick` used an invented `received_payload`
   field and a nested reduce; `Item` now carries `payload` and the loop is flat.
7. **Self-caught:** `Controls.effective/4` returned a parsed scope where the decision needed the
   scope text; changed the return to `scope_text`.

Shell-tooling slips (not code): `sed -i` in BSD form failed on macOS (the shell here is BSD sed);
a test file was written before its directory existed. Both were redone with the right tool.

Count: 3 failures that reached a run (1, 2, 3), 1 timing flake (4), 3 self-caught design or code
rewrites before the first run (5, 6, 7). Upstream noise: Jido and Oban emit compile warnings from
their own code; no rework was needed for either library's API.

Library APIs that worked first time: Oban `Oban.Engines.Lite` with `Oban.Plugins.Cron` and a
custom Ecto migration calling `Oban.Migration.up()`; `Jido.Action` with `Jido.Exec.run/4` (the
`timeout:` and `max_retries:` options); ex_json_schema draft-4 validation of the hello intake.

## Contract issues and chosen readings

Nothing in `docs/cli-contract.md` or `tests/acceptance/` was changed. Where the contract was silent
or ambiguous, the most literal reading was taken:

- **Gate answer order.** `gate approve` checks, in order: item exists (3), actor (6, with
  `gate.refused` when a gate is open), gate open (3). An agent answering an item with no open gate
  gets 6, not 3.
- **Approver membership for humans.** A human id must be in some loaded pack's `approvers` to
  answer a gate, turn a kill off, or set a mode. Any actor may set `kill on` (stopping is free).
- **Unparseable `--payload` JSON** exits 2 (usage). Schema failures exit 7.
- **Shadow mode.** Every decision it would make is reported `planned`, including denials and
  abandon/cap decisions. No events are appended, including `tick.completed`, when every loaded
  pack is in shadow.
- **`tick.completed`** is appended per tick unless the tick is shadow for every pack.
- **Intake actor.** Intake records `human:cli` even when the caller is an agent (MCP or REST),
  because the contract gives intake no `--as`.
- **`COS_AGENT`** with `--as owner` records the actor as `agent:owner`.
- **Malformed control rows** deny every tick (exit 4), including rows for domains or items not
  loaded. Rows are validated on each tick.
- **Cap failure after a failed attempt** is decided in the same tick (so the third failure fails
  the item immediately, as the test requires), while a single failure ends the item's run for that
  tick.
- **Terminal events** (`item.done`, `item.rejected`, `item.failed`) carry the item's last station,
  not null, so `cos status` keeps a station after the item ends.

## Known gaps (not done)

- Script station timeouts abandon the Elixir task but do not kill the OS process.
- `mode log` with an external script is implemented but only checked by manual run, not the suite.
- The agent step only has the fake provider; there is no real model.
- No launchd plist; the packaging step is the release plus the launcher.
- The daemon ticker runs ticks synchronously in one process; Oban cron has per-minute granularity.
- `cos domains` reports pack paths as absolute paths; the contract does not say which form.

## Final verification

Final build (release rebuilt from the committed tree, `mix format --check-formatted` clean):

- `COS_BIN="$PWD/spikes/elixir/bin/cos" just acceptance`: 46 of 46 `ok`, exit 0.
- `bats tests/acceptance/daemon.bats -f "killed mid-step"`: 5 of 5 runs `ok`.
- `mix test` (pure core): 12 tests, 0 failures.
- `just check`: lint, repo tests and leak scan clean.
- Release size: 32 MB (`_build/prod/rel/cos`).
- Manual: Oban Cron fired a tick on a minute boundary with no interval set (job `Cos.Workers.Tick`
  completed, item moved to `waiting_gate`); a script station ran `/bin/cat` over the payload; the
  daemon stopped on SIGTERM in about 1.4 s with empty stderr; MCP exits on stdin EOF.
