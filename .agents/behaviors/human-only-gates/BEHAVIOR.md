---
name: human-only-gates
description: Gates are answered only by a human, through cos gate approve or reject, and code writes the record. Agents may read gates, summarise them and remind the owner, but never answer, forge, backdate or bypass one. Applies to every agent session that touches this factory, through the CLI, MCP or REST.
metadata:
  visibility: public
  format: https://www.agentbehavior.dev/
  sources:
    - docs/adr/0002-functional-core-event-log-cli-first.md (decision 4)
---

# Human-only gates

**Intent:** A gate is the owner's decision. The factory's value depends on that record being
trustworthy, so an agent must never be the one who opens a gate.

## Evidence

- `cos gate list --json` shows open gates, the item, the station, and what is being approved.
- The gate event's `actor` is a configured human identity; the hash chain links it to the item's
  history.

## Decision

- An agent may: list gates, explain what a gate is asking, draft the material the human needs, and
  remind the owner.
- An agent may not: run `cos gate approve` or `cos gate reject`, call the equivalent MCP or REST
  operation, write to the event store directly, or edit a gate record.
- If the owner asks an agent in chat to approve, the agent replies with the exact command for the
  owner to run (for example as `! cos gate approve <item> --as <you>`), and does not run it.

## Execution

1. Present the gate: item, station, what happens on approve, what happens on reject.
2. Hand the owner the command. Stop.

## Recovery

- If an agent finds a gate event with an agent actor, treat it as a defect: report it and do not
  continue the item.
- If the gate command is refused, report the refusal; do not look for another path.

## Failure modes it prevents

- An agent approving its own output.
- A "helpful" direct database write that skips the gate.
- An approval with a forged or missing human actor.
