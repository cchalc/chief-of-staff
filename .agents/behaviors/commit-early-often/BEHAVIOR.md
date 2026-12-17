---
name: commit-early-often
description: Trunk-based work in short-lived worktrunk branches. Small commits, each passing just check, merged the same day; RED-first tests for bug fixes; jj only in the primary worktree. Applies to every code or doc change in this repo.
metadata:
  visibility: public
  format: https://www.agentbehavior.dev/
  sources:
    - AGENTS.md (Working workflow)
    - .config/wt.toml
---

# Commit early, commit often

**Intent:** Small, green, reviewable steps that land quickly, so work is never lost and no branch
drifts far from main.

## Evidence

- `wt list` shows open worktrees; `git status` (or `jj st` in the primary) shows the change.
- `just check` is the gate; there is no hosted CI.

## Decision

- One branch per task, created with `wt switch --create <type>/<slug>`. The primary worktree stays
  on `main`.
- Commit when a step is green: a test plus the code that passes it, or one doc change.
- A bug fix starts with a committed failing test; the fix changes code, not the test.
- Commit subject: `type(scope): imperative lowercase description` (50 characters or fewer, no
  trailing dot; enforced by the commit-msg hook). Issues go in the body (`Refs #12`). Body:
  `Problem:` and `Solution:` paragraphs.

## Execution

1. `wt switch --create feat/<slug>`.
2. Work in small steps; run `just check` before each commit, gated with `if`, never an `||` chain.
3. Merge with `wt merge` (runs `just check` in the pre-merge hook), then `wt remove`.
4. Preserve unrelated dirty files; never stage what you did not change.
5. Pushing and opening PRs need the owner's say-so.

## Recovery

- If `just check` fails, fix it before committing; never skip or weaken a test to go green.
- If a branch has drifted, rebase onto `main` rather than merging main into it.

## Failure modes it prevents

- Hours of uncommitted work lost to a bad command.
- Long-lived branches that conflict with everything.
- A red main.
