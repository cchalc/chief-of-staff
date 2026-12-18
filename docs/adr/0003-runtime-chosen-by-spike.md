# 0003. Choose the runtime by a two-variant spike

**Status:** Accepted (owner, 2026-12-17): Elixir/OTP, see "Owner's decision"
**Date:** 2026-12-16
**Supersedes:** none
**Superseded by:** none

## Context

The owner likes the actor model (Elixir/OTP, the Jido agent framework) and sees TypeScript with
Effect as the pragmatic default for agent tooling. Newer languages (Ship, Blood) are interesting
for their effect systems and content-addressed code, but neither has a stable release, so they are
out of scope as a foundation.

What was verified on 2026-12-16:

- **Oban** runs durable jobs and cron on SQLite through its `Oban.Engines.Lite` engine (Oban docs).
- **Jido** has a stable 2.4.x line; v3 is in beta, and its published guides still show 2.x.
- **Effect 4** has shipped (4.2.x). Its `effect/workflow` (durable workflows) and `effect/cluster`
  (actor-like entities) modules are marked unstable, so minor releases may break them.
- **Effect UI** is a public preview; **Foldkit**, its predecessor, gets only critical fixes.
- **Blood** had not shipped its general-purpose compiler; Ship had no confirmed stable release.

The hard parts of this system are durability, timers, supervision and human gates, not UI. Both
candidates can implement ADR-0002; they differ in how much of it the platform gives for free and
in how stable those parts are.

## Decision

The owner decided on 2026-12-17 after the results below (see "Owner's decision"). The spike:

1. Builds the same thin slice twice, against the same contracts (`docs/cli-contract.md`,
   `schemas/`, `domains/hello/`):
   - **Elixir:** OTP release; Ecto + SQLite; Oban Lite + Cron for ticks; a process per active
     item; Bandit + Plug for REST; an Elixir MCP server library; Jido 2.4.x only for the agent
     step.
   - **Effect:** Bun; Effect SQL on SQLite; Schedule-driven ticks (plus a short `effect/workflow`
     trial); HttpApi for REST; Effect's MCP server support; Schema for packs and events.
2. Requires both to pass the same black-box suite (`tests/acceptance/`).
3. Scores both in `docs/spikes/runtime-scorecard.md`.
4. Timeboxes each variant to about one day. Spike code is throwaway; only the winner's skeleton is
   kept. (Run on 2026-12-17 without a timebox, at the owner's request: keep going until all 46
   pass.)

### Results (2026-12-17)

Full evidence is in [`docs/spikes/runtime-scorecard.md`](../spikes/runtime-scorecard.md). The
spike branches are draft PRs [#3](https://github.com/cchalc/chief-of-staff/pull/3) (Elixir) and
[#2](https://github.com/cchalc/chief-of-staff/pull/2) (Effect).

- Both variants pass all 46 acceptance tests in five interleaved full runs, and both pass the
  kill -9 resume test 20 times out of 20. Durability came from ADR-0002's event log and lease and
  the store's unique completion index; neither needed a workflow engine.
- Weighted score: **Effect 84, Elixir 77**. Effect leads under every single variation of the
  scoring the scorecard lists. Elixir leads only when several go its way at once, and then by one
  point (84 to 83).
- Effect wins on CLI cold start (median 149 ms against 824 ms), fewer unstable or pre-1.0
  packages (3 against 9), code size (1,490 lines against 2,188) and single-binary packaging.
- Elixir wins on agent errors that reached a run (3 against 9), and it read the contract
  fail-closed where Effect did not: Effect let a human id that is in no pack's `approvers` lift a
  kill.
- Effect's instability is concentrated: its 3 unstable packages carry the HTTP server, the MCP
  server and the SQLite driver.

### Recommendation (for the owner to accept or reject)

Adopt **Effect 4 on Bun**, keeping durability in the event log rather than `effect/workflow`. Do
these first:

1. Fix the fail-open reading, and add the missing acceptance test that a non-approver human cannot
   lift a kill or relax a mode.
2. Keep the unstable modules (HTTP, MCP, SQL driver) behind the shells' ports, pin Effect's minor
   version, and upgrade it deliberately with the acceptance suite as the gate.
3. Tighten the contract where the variants diverged (see the scorecard's findings).
4. Re-resolve `bun.lock` from the public registry.
5. Remove Elixir from `devenv.nix`.

Choose **Elixir/OTP** instead if the actor model and OTP supervision of many long-lived watchers
matter more than the scored criteria. In that case, build the thin-client CLI first and measure
it (it is meant to close the cold-start gap), and accept the 0.x SQLite, YAML and JSON-Schema
libraries.

### Owner's decision (2026-12-17)

The owner chose **Elixir/OTP** for the core and daemon, against the weighted score, as the
alternative above allows. The reasons are judgment, not a rescoring: the actor model and OTP
supervision suit many long-lived factories and watchers (criterion 9), and the spike split along
that line. Effect won shell concerns (cold start, packaging, lines on the MCP and REST surfaces)
and was weakest on its durable and actor-like modules; Elixir had fewer agent errors reach a run
and read the contract fail-closed. The scores above stand as measured.

1. Elixir/OTP is the runtime for `cos`, the daemon and the core. The CLI stays an Elixir release;
   build a thin client only if measured cold start becomes a problem.
2. Jido orchestrates the factories, over the event log: see
   [ADR-0004](0004-jido-orchestrates-factories-over-the-event-log.md).
3. Before real domains: add the acceptance test that a non-approver human cannot lift a kill or
   relax a mode, and tighten the contract where the variants diverged (the scorecard's findings).
4. A human UI is deferred to its own ADR, which also picks its stack. Whatever it is, it is a
   separate client over REST, not MCP: by contract MCP can never answer a gate.

## Options considered

- **Elixir/OTP + Oban, Jido at the edge.** Most mature durability on SQLite, native supervision
  and timers. Cost: a smaller ecosystem for integrations, and agents write less Elixir than TS.
- **Effect TS v4 on Bun.** Typed end to end, large integration ecosystem, typed HTTP and Schema.
  Cost: the durable parts are unstable, Effect 4 is newer than most model training data.
- **Hybrid** (Elixir core, Effect clients). Two toolchains to maintain for one person; rejected
  unless the spike shows a clear split.
- **Decide without a spike.** Faster, but the owner asked for strong evidence.

## Consequences

- Real domains wait until the spike ends and this ADR is accepted.
- The acceptance suite becomes the regression gate whichever runtime wins.
- The losing toolchain is removed from `devenv.nix` when this ADR is accepted. (Done
  2026-12-17: Bun and JavaScript removed. The UI ADR may add a TypeScript toolchain back for the
  client only.)
