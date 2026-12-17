# 0001. Record architecture decisions

**Status:** Accepted (owner, 2026-12-16)
**Date:** 2026-12-16
**Supersedes:** none
**Superseded by:** none

## Context

This repo is built mostly by agents across many sessions and harnesses. A session's reasoning is
lost when its context ends, and agents re-open settled questions when nothing records them. The
project is also meant to be portable: a later port (for example into an employer's repo) needs to
know why each choice was made, not only what was built.

## Decision

1. Architecture decisions are recorded as ADRs in `docs/adr/`, in the format in
   [`README.md`](README.md) (numbered files, a fixed template, statuses, an index updated in the
   same commit).
2. Per-session reasoning is recorded with deciduous (a decision graph that agents write through
   MCP). It complements ADRs; it does not replace them.
3. An agent may draft an ADR as Proposed. Only the owner accepts or rejects one.
4. Before changing something an Accepted ADR covers, an agent reads that ADR and either follows it
   or proposes a superseding ADR.

## Options considered

- **No records, rely on commit messages.** Commits explain a change, not the road not taken.
- **deciduous only.** Good for in-session reasoning, but a graph of nodes is a poor place for a
  durable, reviewable architecture argument.
- **Date-prefixed ADR files.** Works, but numbers make supersession chains easier to cite.

## Consequences

- Each architecture change carries a small writing cost, paid once.
- Settled questions have a citable answer (`ADR-0002`).
- The leak scan covers `docs/adr/` like any tracked file, so ADRs must stay free of private context.
