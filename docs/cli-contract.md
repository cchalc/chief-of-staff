# `cos` CLI contract, version 1

Every runtime implements this contract exactly. The black-box suite in `tests/acceptance/` is its
executable form. If the two disagree, the suite is wrong or the contract is ambiguous; fix one of
them in the same change. Decisions behind it: [ADR-0002](adr/0002-functional-core-event-log-cli-first.md).

## Conventions

- **Output.** Every command except `daemon` and `mcp` prints exactly one JSON object on stdout and
  nothing else. `--help` is the only text output.
- **Errors** print one JSON object on stderr, with stdout empty:
  `{"error": {"code": "<code>", "message": "<one sentence>"}}`.
- **Actors.** `--as <id>` names the caller: a human id from a pack's `approvers` (written to events
  as `human:<id>`), or `agent:<name>` for an agent. Commands that change state and take no `--as`
  record `system` (ticks) or `human:cli` (intake). When the environment has `COS_AGENT` set to any
  non-empty value, the caller is an agent regardless of `--as`. This is a speed bump for harness
  hooks, not a security boundary.
- **Times** are RFC 3339 UTC with milliseconds (`2026-12-16T09:00:00.000Z`).

## Exit codes

| Code | Name | Meaning |
| :-- | :-- | :-- |
| 0 | `ok` | Success |
| 1 | `internal` | Unexpected failure (including an unknown store version) |
| 2 | `usage` | Bad arguments |
| 3 | `not_found` | No such item, domain or gate |
| 4 | `denied` | Controls deny the action (kill, fail-closed read, malformed control) |
| 5 | `lease_held` | Another tick holds the lease; nothing was done |
| 6 | `refused` | The actor may not do this (for example an agent answering a gate), or the item is not in a state that allows it |
| 7 | `invalid` | A payload or domain pack fails validation |
| 8 | `integrity` | A hash chain does not verify |

The error `code` field is the name in this table.

## Environment

| Variable | Default | Meaning |
| :-- | :-- | :-- |
| `COS_HOME` | `~/.local/state/chief-of-staff` | Directory of `cos.db`; created if missing |
| `COS_DOMAIN_PATHS` | `./domains` | Colon-separated directories, each holding `<name>/domain.yaml` |
| `COS_MODEL_PROVIDER` | `fake` | Model provider for agent stations |
| `COS_FAKE_DELAY_MS` | `0` | The fake provider waits this long before answering |
| `COS_FAKE_FAIL` | unset | When `1`, the fake provider fails every call |
| `COS_LEASE_TTL_S` | `30` | Tick lease TTL; the holder renews at least every TTL/3 |
| `COS_PORT` | `7717` | Localhost port for the daemon's REST listener |
| `COS_TICK_INTERVAL_MS` | unset | When set, the daemon also ticks every interval (tests use this) |
| `COS_AGENT` | unset | Non-empty marks the caller as an agent (see Actors) |

## Domain packs

Packs load from every directory in `COS_DOMAIN_PATHS`, in order. Each must validate against
[`schemas/domain-pack.schema.json`](../schemas/domain-pack.schema.json), and the runtime also
checks:

- `name` equals the directory name;
- station ids are unique; `flow.start` and every `from` and `to` name a declared station or a
  terminal (`done`, `rejected`);
- every station is reachable from `flow.start`, and the flow has no cycles;
- a `gate` station has exactly an `approved` and a `rejected` transition; any other station has
  exactly one `completed` transition;
- every `shows` entry names a station that precedes the gate.

A pack that fails any check, or two packs with the same name, makes **every** command that loads
packs exit 7. A bad pack never runs partially.

## Item lifecycle

An item's **state** is derived from its events:

| State | Meaning |
| :-- | :-- |
| `ready` | Its next station can run on the next tick |
| `waiting_gate` | A gate is open; only a human answer moves it |
| `done`, `rejected`, `failed` | Terminal; nothing more happens |

**Stations.** A station run appends `station.started` (attempt *n*), then exactly one of
`station.completed` (payload `{"output": …, "spend_usd": …}`) or `station.failed` (payload
`{"error": …}`). An `agent` station's output is the provider's text. The `fake` provider returns
`"[fake] "` followed by the rendered prompt, costs 0, and honours `COS_FAKE_DELAY_MS` and
`COS_FAKE_FAIL`. Prompt templates substitute `{{payload.<field>}}` and `{{outputs.<station>}}`;
any other `{{…}}` is a pack error.

**Crash recovery.** A `station.started` with no matching completed or failed event, seen by a tick
that holds the lease, is stale. That tick appends `station.abandoned` for it, then starts attempt
*n + 1*. Execution is at-least-once; **completion is recorded at most once** (the store's unique
index enforces it).

**Caps.** Started attempts, including abandoned ones, count toward `caps.max_attempts`. When a
station has failed or been abandoned `max_attempts` times, or the item's spend reaches
`caps.max_spend_usd`, the tick appends `item.failed` and the item is terminal.

**Gates.** Reaching a gate appends `gate.opened`. Only `cos gate approve|reject` answers it (one
`gate.answered` event, payload `{"answer": "approved"|"rejected", "note": …}`), followed by the
next station or `item.done` / `item.rejected`.

## Controls

Scopes are `global`, `domain:<name>` and `item:<item_id>`. Keys:

- `kill`: `on` or `off`. A kill `on` at any applicable scope denies.
- `mode`: `shadow`, `log` or `enforce`. The effective mode is the strictest of the pack default and
  every applicable `mode` control (`shadow` is strictest).

A control row with an unknown key or value, or a controls table that cannot be read, **denies**:
`cos tick` exits 4 and changes nothing.

Effect of mode on a tick:
- `shadow`: decides what it would do and reports it with `"result": "planned"`; appends no events
  at all, not even `tick.completed`.
- `log`: runs stations, but a `script` station with `external: true` appends `station.completed`
  with payload `{"skipped": "mode=log"}` instead of running.
- `enforce`: runs everything.

**Stopping is free, starting needs a human.** Any actor, including an agent, may set `kill on`. Only
a human may set `kill off` or make a mode less strict, and a human is an id in some loaded pack's
`approvers` (see Actors); any other id is refused like an agent. A refused change appends
`control.refused` and exits 6.

## Storage

The store is `$COS_HOME/cos.db`, SQLite, created with [`schemas/store.sql`](../schemas/store.sql)
unchanged, and `PRAGMA user_version = 1`. Events are append-only. Tests may read the store, and
may write to it only to simulate corruption.

### Hash chain

Each event's `hash` is the lowercase hex SHA-256 of these fields, joined with `\n` (a newline), in
this order, with NULL written as the empty string and `attempt` in decimal:

```
prev_hash, stream, item_id, domain, type, station, attempt, payload, actor, at
```

`payload` is hashed exactly as stored. `prev_hash` is the `hash` of the previous event (by `seq`)
in the same `stream`, or NULL for the first.

## Commands

### `cos domains`

```json
{"domains": [{"name": "hello", "version": 1, "mode": "enforce", "path": "<dir>/hello"}]}
```

### `cos intake <domain> --payload <json|->`

Validates the payload against the pack's `intake` schema (exit 7 on failure) and appends
`item.received` (payload = the intake payload). `-` reads the JSON from stdin.

```json
{"item_id": "<id>", "domain": "hello", "state": "ready", "station": "draft"}
```

Item ids are opaque strings, unique per store.

### `cos status [<item_id>]`

```json
{"item_id": "<id>", "domain": "hello", "state": "waiting_gate", "station": "approve",
 "outputs": {"draft": "[fake] …"}, "attempts": {"draft": 1}, "spend_usd": 0}
```

With no id: `{"items": [<status>, …]}`, newest first.

### `cos events <item_id>`

`{"events": [<event>, …]}` in `seq` order; each matches
[`schemas/event.schema.json`](../schemas/event.schema.json), with `payload` as a JSON object.

### `cos tick [--domain <name>]`

Resolves controls (exit 4 on deny), takes the `tick` lease (exit 5 if held), then advances every
non-terminal, non-waiting item until it reaches a gate, a terminal state, a failure or a deny. An
item whose own controls deny it gets `control.denied` and is skipped. Appends `tick.completed` to
the `ticks` stream (except in shadow mode) and releases the lease.

```json
{"tick_id": "<id>", "steps": [{"item_id": "<id>", "station": "draft", "result": "completed"}]}
```

`result` is one of `completed`, `failed`, `abandoned`, `gate_opened`, `denied`, `planned`, `done`,
`rejected`.

### `cos gate list [--domain <name>]`

```json
{"gates": [{"item_id": "<id>", "domain": "hello", "station": "approve", "ask": "Keep this reply?",
            "shows": {"draft": "[fake] …"}, "approvers": ["owner"]}]}
```

### `cos gate approve|reject <item_id> --as <human> [--note <text>]`

Exit 3 if the item has no open gate. Exit 6 (and a `gate.refused` event) when the actor is an
agent, `COS_AGENT` is set, or the id is not in the pack's `approvers`. On success:

```json
{"item_id": "<id>", "station": "approve", "answer": "approved", "state": "done"}
```

### `cos kill on|off [--scope <scope>] --as <actor>`

Default scope `global`. Appends `control.set` to the `controls` stream.

```json
{"scope": "global", "key": "kill", "value": "on"}
```

### `cos mode shadow|log|enforce [--scope <scope>] --as <actor>`

Same shape as `kill`, with `"key": "mode"`.

### `cos verify`

Recomputes every stream's hash chain. `{"ok": true, "streams": <n>, "events": <n>}`, or exit 8
with the first broken event's `seq` and `stream` in the error message.

### `cos daemon`

Runs until SIGTERM or SIGINT. Once listening it prints one line, `{"ready": true, "port": <n>}`,
on stdout. It ticks every domain on its pack `schedules` and, when `COS_TICK_INTERVAL_MS` is set,
on that interval as well. It serves REST on `127.0.0.1:$COS_PORT`:

| Route | Maps to |
| :-- | :-- |
| `GET /v1/health` | `{"ok": true}` |
| `GET /v1/items` | `cos status` |
| `GET /v1/items/{id}` | `cos status <id>` (404 when unknown) |
| `GET /v1/items/{id}/events` | `cos events <id>` |
| `GET /v1/gates` | `cos gate list` |
| `POST /v1/items` | `cos intake` (body `{"domain": …, "payload": …}`; 201) |

REST never answers gates and never changes controls in contract version 1.

### `cos mcp`

An MCP server on stdio (JSON-RPC, protocol version `2025-06-18` or later). Tools:

| Tool | Maps to |
| :-- | :-- |
| `cos_domains` | `cos domains` |
| `cos_intake` | `cos intake` |
| `cos_status` | `cos status` |
| `cos_events` | `cos events` |
| `cos_gate_list` | `cos gate list` |
| `cos_kill_on` | `cos kill on` (as `agent:mcp`) |

There is no tool that answers a gate, turns a kill off or relaxes a mode.
