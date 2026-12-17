# 0002. Functional core, append-only event log, CLI-first shells

**Status:** Accepted (owner, 2026-12-16)
**Date:** 2026-12-16
**Supersedes:** none
**Superseded by:** none

## Context

The factory moves work items through declared stations with human approval gates, across several
life domains, and must be callable from many agent harnesses. Requirements that shape the design:

- **Durable and auditable.** An item's history must survive crashes and be explainable later.
- **Safe by default.** A failure in the control path must never be read as permission, and an
  agent must never be able to approve its own work.
- **Callable from anywhere.** Interactive agents (Claude Code, pi) speak MCP. Scheduled automation
  servers commonly run "a scheduled session that runs one shell command", and their sandboxes
  often deny outbound network by default; some have no agent-to-agent protocol. A shell command is
  the one surface every harness supports.
- **Pluggable domains.** House, hobbies and projects packs here; private packs (such as a work
  port) live in other repos.
- **Portable.** The runtime language is still open (ADR-0003), so the contracts must not depend on
  it.

Prior art reviewed: a factory with declared stations and gates, a pure decide function, an
append-only event log, a lease, fail-closed controls, human-only gates recorded by code, and
created-paused automation sync; and an orchestrator/worker kit with decision cards and caps.

## Decision

1. **Functional core.** The core is two pure functions: `decide(state, controls) -> action` and
   `transition(state, event) -> state`. An item's state is the fold of its events. No I/O in the
   core.
2. **Append-only event log in SQLite.** One `events` table (`seq, item_id, domain, type, payload,
   actor, at, prev_hash, hash`), hash-chained per item. A `leases` table allows one tick at a time
   (TTL longer than a step timeout). A `controls` table holds kills and modes. The database lives
   in `$COS_HOME`, outside the repo.
3. **Fail-closed controls.** Kills at global, domain and item scope; deny wins; a lower scope can
   only be stricter. Modes are `shadow` (no writes), `log` (records only), `enforce` (acts). A
   control that cannot be read, or is malformed, denies.
4. **Human-only gates.** A gate is answered only by `cos gate approve|reject <item> --as <human>`.
   Code writes the gate event. The actor must be a configured human, never an agent identity.
   Agents get read-only gate tools.
5. **Domain packs are data.** `domains/<name>/domain.yaml`, validated by
   `schemas/domain-pack.schema.json`, declares stations (`deterministic`, `script`, `agent`,
   `gate`), transitions, schedules, the default mode, and caps. Packs load from `./domains`, then
   from each directory in `COS_DOMAIN_PATHS`.
6. **Shells over one core API, CLI first.** The `cos` CLI (JSON output, fixed exit codes; see
   `docs/cli-contract.md`) is the universal surface. An MCP server serves interactive agents. REST
   on `127.0.0.1` serves anything that cannot run a command. Agent-to-agent protocols are deferred.
7. **Local daemon.** `cos daemon` supervises the scheduler and tick loop on the owner's machine
   (launchd later). No cloud service until a need is proven.
8. **Model calls behind a port.** Agent stations call a `ModelProvider` chosen by
   `COS_MODEL_PROVIDER`. Tests use the offline `fake` provider.

## Options considered

- **Server-first (REST service as the only surface).** Blocks harnesses that can only run a
  command, and needs auth and hosting from day one.
- **A workflow engine as the source of truth** (for example a durable-execution library). Ties the
  data model to one runtime before ADR-0003 is decided; the event log keeps that choice open.
- **Mutable status rows instead of events.** Simpler reads, but no history, no hash chain, and
  crash recovery becomes guesswork.

## Consequences

- The black-box acceptance suite (`tests/acceptance/`) tests behaviour through the CLI, so it
  survives the runtime choice and any later rewrite.
- Reads need a fold (or a cached projection) over events; fine at personal scale.
- Every new surface (MCP tool, REST route) must map onto an existing core operation; a surface
  never gains a capability the CLI lacks.
- We would know this was wrong if most callers end up needing push notifications or streaming
  that a command-shaped API cannot express.
