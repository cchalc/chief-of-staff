---
name: fail-closed-controls
description: How the factory checks kills, modes and caps before acting. Deny wins, a lower scope can only be stricter, and any error, unreadable control or malformed row denies. Applies to every tick, every station entry and every write the factory makes, and to any code change in the control path.
metadata:
  visibility: public
  format: https://www.agentbehavior.dev/
  sources:
    - docs/adr/0002-functional-core-event-log-cli-first.md (decision 3)
---

# Fail-closed controls

**Intent:** The factory stops when it cannot prove it is allowed to run. A kill is always honored,
and a failure in the control path is never read as permission.

## Evidence

For each tick and station entry the factory records, as an event:
- the controls that applied (global, domain, item) and their mode;
- the spend so far against the item's cap;
- the decision (`allow` or `deny`) and its one-line reason.

## Decision

- **Resolution order:** pack defaults, then `controls` rows, then the item. A lower level can only
  be stricter.
- **Deny wins.** A kill at any applicable scope denies.
- **Fail closed.** Deny when the controls cannot be read, a row is malformed, a mode is unknown, or
  the pack fails schema validation.
- **Modes move one step at a time:** `shadow` → `log` → `enforce`, by the owner only.

## Execution

1. Resolve controls first. No model call, script or write happens before the decision is known.
2. On deny, append a `control.denied` event with the reason and stop. No model call.
3. Operators use `cos kill on|off --scope <scope>`; each change is an event.
4. Every change to control code adds or keeps an acceptance test for the fail-closed path.

## Recovery

- If the controls store is missing or corrupt, the factory denies. Repair the store; never disable
  the check to get running.
- If a kill was set by mistake, turn it off at the same scope.

## Failure modes it prevents

- A failed read treated as "no kill", so a killed factory keeps running.
- A domain loosening a global kill.
- A model call (and spend) before the check.
