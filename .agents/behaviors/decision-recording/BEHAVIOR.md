---
name: decision-recording
description: Where decisions go. Architecture decisions that outlive a session become ADRs in docs/adr; reasoning inside a session (options tried, choice, outcome) goes to deciduous. Applies whenever an agent chooses between real alternatives, changes something an ADR covers, or finishes a session that made a notable choice.
metadata:
  visibility: public
  format: https://www.agentbehavior.dev/
  sources:
    - docs/adr/0001-record-architecture-decisions.md
    - docs/adr/README.md
---

# Decision recording

**Intent:** Settled questions stay settled, and anyone porting this repo can see why it is shaped
the way it is.

## Evidence

- Read `docs/adr/README.md` and any ADR that covers the area you are changing.
- Check deciduous for earlier reasoning on the same question.

## Decision

- **ADR** when the choice changes how components fit together, a contract (CLI, schemas, event
  log), a runtime or dependency, or a safety rule. Draft it as Proposed; the owner accepts it.
- **deciduous** for in-session choices: which approach was tried, what was rejected and why, and
  the outcome. Promote a deciduous decision to an ADR when it proves architectural.
- **Neither** for routine choices a reviewer would not question.

## Execution

1. New ADR: `just adr-new "Decision as a sentence"`, fill in the template, keep the index row in
   the same commit.
2. Changing an Accepted decision: write a superseding ADR; never edit the old decision away.
3. deciduous entries follow the public-repo-hygiene behavior: no private context in node text.

## Recovery

- If code already contradicts an Accepted ADR, raise it with the owner: either fix the code or
  propose a superseding ADR. Do not quietly edit the ADR to match.

## Failure modes it prevents

- Re-arguing a settled question every session.
- An ADR silently rewritten after the fact.
- A decision graph that leaks private context into a public repo.
