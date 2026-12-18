# Architecture decision records

One decision per file, named `NNNN-kebab-title.md`, numbered in order and never reused. Start one
with `just adr-new "Decision title as a sentence"`, which copies
[`0000-template.md`](0000-template.md) and adds a Proposed row below.

**Statuses:** Proposed, Accepted, Rejected, Superseded. Only the owner moves a record to Accepted
or Rejected. A decision is never edited away: to change it, write a new ADR that supersedes it and
set both records' `Supersedes` / `Superseded by` fields. Small corrections that leave the decision
intact go in an `**Amended:** YYYY-MM-DD: what changed` line under the status.

**Same change, same commit:** a new or changed ADR updates this index in the same commit.

**ADRs vs deciduous:** an ADR records an architecture decision that outlives a session. deciduous
records the reasoning inside a session (options tried, what was chosen and why). When a deciduous
decision turns out to shape the architecture, promote it to an ADR and link the deciduous node ID.
See [`.agents/behaviors/decision-recording/`](../../.agents/behaviors/decision-recording/BEHAVIOR.md).

| ADR | Decision | Status | Date |
| :-- | :-- | :-- | :-- |
| [0001](0001-record-architecture-decisions.md) | Record architecture decisions | Accepted | 2026-12-16 |
| [0002](0002-functional-core-event-log-cli-first.md) | Functional core, append-only event log, CLI-first shells | Accepted | 2026-12-16 |
| [0003](0003-runtime-chosen-by-spike.md) | Choose the runtime by a two-variant spike (chose Elixir/OTP) | Accepted | 2026-12-16 |
| [0004](0004-jido-orchestrates-factories-over-the-event-log.md) | Jido orchestrates factories over the event log | Proposed | 2026-12-17 |
