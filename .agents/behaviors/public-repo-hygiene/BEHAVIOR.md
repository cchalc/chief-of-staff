---
name: public-repo-hygiene
description: This repo is public. Nothing from the owner's job, employer, clients, colleagues or private life may reach a tracked file, a commit message, a PR, an issue, or a log that is committed. Applies to every write, commit, push and PR in this repo, and to every domain pack, ADR, fixture and example.
metadata:
  visibility: public
  format: https://www.agentbehavior.dev/
  sources:
    - AGENTS.md (Public repo)
    - scripts/leak-scan.sh
---

# Public repo hygiene

**Intent:** The core is generic and safe to publish, and it can be ported into a private or
employer repo later. Private context flows in only at runtime, from gitignored settings and from
domain packs that live in other repos. Nothing private ever flows out through git.

## Evidence

Before writing, committing or pushing:
- Is this content about a specific employer, client, colleague, account, internal tool, internal
  URL, or a real household detail? If yes, it does not belong here.
- Does it name a value that lives in `.env.local` (a path, an ID, a host)?
- Run `just leak-scan`. It checks tracked files, new unignored files, and unpushed commit
  messages, using generic patterns plus the owner's private word list in `.leak-terms.local`.

## Decision

- **Generic or out.** Examples use `example.com`, made-up names ("Acme"), and the `hello` domain.
- **Work-specific parts belong to the port, not the core.** Automation-server sync, model-gateway
  routing, and work domain packs are written in the private repo that adopts this core.
- **Private packs load at runtime** through `COS_DOMAIN_PATHS`; they are never copied in.
- **A failed or incomplete scan is a failure.** Exit 2 ("scan incomplete") never counts as clean.
- **One accepted exception:** a `Co-authored-by:` trailer that the owner's tooling requires on
  agent commits. It names an internal tool and the employer's email domain, but no work content.
  The owner accepted it on 2026-12-16, before the first push, and the leak scan skips those lines.
  Any other private context in a commit message is still a leak.

## Execution

1. Write the generic version first. If a feature only makes sense with private context, stop and
   design an extension point (a pack field, a provider port, an env setting) instead.
2. Run `just check` (which includes `leak-scan`) before every commit and push.
3. Write commit messages and PR text as carefully as code: they are public too.

## Recovery

- If the scan finds a leak before push: remove it, and if it was committed, amend or rewrite the
  unpushed commits. Do not add an allowlist entry to hide a real leak.
- If a leak was already pushed: stop and tell the owner immediately. Rewriting public history and
  rotating any exposed secret is the owner's call.
- If a private term is missing from `.leak-terms.local`, ask the owner to add it; do not add it to
  any tracked file.

## Failure modes it prevents

- An employer name, internal tool name or colleague's name in an ADR, example or commit message.
- A real path or ID copied from `.env.local` into docs.
- A private domain pack committed "just for testing".
- Writing the private word list into a tracked file, which leaks every term at once.
