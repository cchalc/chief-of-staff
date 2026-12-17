# 0003. Choose the runtime by a two-variant spike

**Status:** Proposed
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

Pending the spike. The spike:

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
   kept.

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
- The losing toolchain is removed from `devenv.nix` when this ADR is accepted.
