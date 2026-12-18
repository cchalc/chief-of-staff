# 0004. Jido orchestrates factories over the event log

**Status:** Proposed
**Date:** 2026-12-17
**Supersedes:** none
**Superseded by:** none

## Context

ADR-0003 chose Elixir/OTP. The owner wants Jido, the Elixir agent framework, to orchestrate every
factory (one per domain pack), not only to run the agent step as the spike did
(`Cos.Agent.ModelAction`, a `Jido.Action` run with `Jido.Exec.run/4`).

ADR-0002 is Accepted and fixes the ground rules: the core is the pure `decide` and `transition`,
an item's state is the fold of its events, the hash-chained event log in `cos.db` is the record,
the `tick` lease allows one tick at a time, gates are answered only by a configured human, and no
surface gains a capability the CLI lacks.

What was verified against the Jido 2.4.0 guides and README (2026-12-17):

- `cmd/2` is pure: `{agent, directives} = MyAgent.cmd(agent, action)`. Directives describe
  effects that the runtime carries out; they never change agent state.
- `Jido.AgentServer` runs an agent as a process; `Jido.Agent.InstanceManager` starts or resumes
  keyed agents.
- Jido has its own persistence: `checkpoint/2` and `restore/2` callbacks, `Jido.Persist.thaw/3`,
  pluggable `Jido.Storage` back ends, and threads with revisions.
- Jido 3 is in beta. The spike pinned 2.4.x, which pulls four 0.x packages (`zoi`, `splode`,
  `time_zone_info`, `multigraph`).

Assumed, not yet measured: that a Jido-run daemon still passes the kill -9 resume test 20 times
out of 20, and that its cold start does not affect the CLI (Jido starts only in the daemon).

## Decision

1. **One Jido agent per factory.** `cos daemon` starts a supervised `Jido.AgentServer` for each
   loaded domain pack. A factory agent decides when its domain ticks and routes work between
   stations.
2. **The event log stays the only source of truth.** A factory agent's state is a projection: its
   `restore/2` rebuilds it by folding the domain's events from `cos.db`. Jido checkpoints,
   storage and threads are not used as a record. If one is enabled for speed, it is a disposable
   cache that a fold can replace.
3. **The core stays pure and owns the rules.** Factory actions call `decide` and `transition`.
   Directives become station runs and event appends, which the shell executes while holding the
   `tick` lease. The lease, not Jido, decides who ticks, so `cos tick` from the CLI and a factory
   agent never run at once.
4. **Every effect goes through `Cos.Ops`.** Work passed between factories travels as Jido signals
   but lands through an existing operation (for example intake). No signal or action answers a
   gate, lifts a kill or relaxes a mode.
5. **Jido stays behind one boundary.** Jido code lives in `Cos.Factory.*` and the agent-station
   port. The core, store and surfaces do not import Jido, so a move to Jido 3 touches only that
   namespace. Pin Jido to 2.4.x.
6. **The CLI is unchanged.** One-shot commands do not start Jido; the black-box suite in
   `tests/acceptance/` stays the gate, and must pass before and after the change.

## Options considered

- **Jido only at the agent step; OTP supervisors and the tick orchestrate** (what the spike
  built). Least Jido surface, fewest dependencies to track. Rejected: the owner wants factories
  to be Jido agents, so later agentic routing between factories uses one model.
- **Jido orchestrates with its own persistence as the record.** The least glue code. Rejected: a
  second store would compete with the hash-chained log, and crash recovery would have two answers.
- **Jido orchestrates over the event log** (chosen). Jido's pure `cmd/2` and directives match
  `decide` and `transition` closely; the cost is a projection rebuild on start.

## Consequences

- Restarting a factory agent costs a fold of its domain's events. That is cheap at personal scale;
  add a cached projection only if it is measured to be slow.
- Two layers can decide when to tick (Oban Cron schedules and factory agents). Keep one: Cron may
  only send a factory a signal.
- Jido's 0.x transitive packages and its move to v3 are a maintenance cost to plan for.
- Tests: an ExUnit test that a restarted factory agent's state equals the fold of its events, and
  the kill -9 daemon test 20 runs out of 20, both before this is Accepted.
- **We would know this was wrong** if a factory agent's state disagrees with the fold of its events,
  if gate or control changes appear that did not go through `Cos.Ops`, or if Jido 3 forces changes
  outside `Cos.Factory.*`.
