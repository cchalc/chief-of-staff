# Glossary

The words this project uses, so humans, agents and code say the same thing. Terms only; how things
are built is in `docs/adr/` and `docs/cli-contract.md`. Terms not built yet are marked *(planned)*.

## Work

**Item**: one unit of work moving through a domain's stations (one bill, one renewal, one idea).
Identified by an `item_id`. _Avoid_: task, job, ticket.

**Domain**: an area of life the factory serves (house, hobbies, projects, a private work port).
_Avoid_: tenant, workspace.

**Domain pack**: the data that defines a domain: its stations, transitions, schedules, default mode
and caps, in `domain.yaml`. _Avoid_: plugin, module.

**Intake**: how an item enters a domain (`cos intake`). The first event of every item.

## Stations and gates

**Station**: one step in a domain's flow. Kinds: `deterministic` (pure code), `script` (a command),
`agent` (a model call), `gate` (a human decision). _Avoid_: stage, node.

**Gate**: a station that waits for a human to approve or reject. Only a human answers it.
_Avoid_: checkpoint (which means something else), approval step.

**Checkpoint**: a review point that records but blocks nothing. *(planned)*

**Transition**: the rule that picks the next station from the current one and its outcome.

## Runtime

**Tick**: one pass of the factory: resolve controls, take the lease, decide and run the next step
for each eligible item, record events. Fired by the scheduler or by `cos tick`.

**Lease**: the lock that lets only one tick run at a time. It expires (TTL) so a crashed tick
cannot block forever.

**Event**: one append-only record of something that happened to an item. State is the fold of
events. _Avoid_: log line, status update.

**Daemon**: the long-running local process (`cos daemon`) that hosts the scheduler and the
listeners.

## Controls

**Control**: a setting that can stop or limit the factory: a kill, a mode or a cap.

**Kill**: a control that denies all work at a scope (global, domain, item). Deny wins.

**Mode**: how much the factory may do: `shadow` (decide, write nothing), `log` (record events, take
no external action), `enforce` (act).

**Cap**: a limit per item, such as model spend or attempts.

## Surfaces

**Shell**: a way in to the core: the `cos` CLI, the MCP server, or the localhost REST API. Every
shell maps onto the same core operations. _Avoid_: interface, adapter (for this meaning).

**Model provider**: the port an agent station calls for a model. `fake` is offline and
deterministic.

**Port** (of the repo): a copy of this core adopted into another (often private) repo, which adds
its own packs and integrations. _Avoid_: fork (a port may not keep history).
