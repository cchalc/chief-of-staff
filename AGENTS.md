# Chief of Staff: agent guide

A personal admin-task **factory**: a generic core moves work items through declared stations and
human gates, with pluggable **domain packs** (house, hobbies, projects; private packs from other
repos). Read this file first. Terms are defined in [`CONTEXT.md`](CONTEXT.md); decisions are in
[`docs/adr/`](docs/adr/README.md).

> **This repo is public.** Nothing from the owner's job, employer, clients, colleagues or private
> life goes in a tracked file, commit message, PR or issue. Follow
> [`public-repo-hygiene`](.agents/behaviors/public-repo-hygiene/BEHAVIOR.md). `just check` runs
> the leak scan.

## Status

Phase 0 (foundation) and Phase 1 (contracts) are in place. The runtime is Elixir/OTP
([ADR-0003](docs/adr/0003-runtime-chosen-by-spike.md), Accepted). Jido orchestrating the factories
over the event log is Proposed in [ADR-0004](docs/adr/README.md). There is no `cos`
implementation on `main` yet; the Elixir spike skeleton is promoted next.

## Layout

| Path | Purpose |
| :-- | :-- |
| `AGENTS.md` | This guide (`CLAUDE.md` imports it) |
| `CONTEXT.md` | Glossary: the words to use, and the words to avoid |
| `REVIEW.md` | How to review a change: four passes, three severities |
| `CHANGELOG.md` | Keep a Changelog; one entry per user-visible change |
| `docs/adr/` | Architecture decision records and their index |
| `docs/cli-contract.md` | The `cos` CLI contract every runtime implements |
| `docs/spikes/` | Spike plans and scorecards (spike code lives on spike branches) |
| `schemas/` | JSON Schemas: domain packs and events |
| `domains/<name>/domain.yaml` | Public domain packs (`hello` is the reference pack) |
| `tests/repo/` | Offline tests for repo tooling (bats) |
| `tests/acceptance/` | Black-box `cos` suite, run with `COS_BIN=… just acceptance` |
| `scripts/` | `leak-scan.sh`, `adr-new.sh` |
| `.agents/behaviors/` | Binding agent behaviors ([agentbehavior.dev](https://www.agentbehavior.dev/) format) |
| `.deciduous/` | deciduous decision graph: `graph.json` is tracked (leak-scanned), the database is not |
| `.claude/`, `.mcp.json` | deciduous's Claude Code commands, skills and hooks, and its MCP server |
| `.config/wt.toml` | Worktrunk hooks: link `.env.local`, `direnv allow`, `just check` before merge |
| `devenv.nix`, `.envrc` | Reproducible shell (Nix devenv) loaded by direnv |
| `.env.example` | Setting names only; copy to the gitignored `.env.local` |
| `.leak-terms.local` | Gitignored, owner-only: private words the leak scan refuses (never tracked) |

## Agent behaviors

Before acting on anything a behavior governs, read its `BEHAVIOR.md` and follow it.

- [`public-repo-hygiene`](.agents/behaviors/public-repo-hygiene/BEHAVIOR.md): nothing private,
  ever; private packs load at runtime.
- [`fail-closed-controls`](.agents/behaviors/fail-closed-controls/BEHAVIOR.md): deny wins; a
  failed read denies.
- [`human-only-gates`](.agents/behaviors/human-only-gates/BEHAVIOR.md): agents never answer a gate.
- [`decision-recording`](.agents/behaviors/decision-recording/BEHAVIOR.md): ADRs for architecture,
  deciduous for session reasoning.
- [`commit-early-often`](.agents/behaviors/commit-early-often/BEHAVIOR.md): short worktrunk
  branches, small green commits.

## Working workflow

- **Environment.** `cd` into the repo; direnv loads `.env.local` and the devenv shell. Never
  install tools with Homebrew; add them to `devenv.nix`.
- **Branches.** Trunk-based. The primary worktree stays on `main`. Each task gets a short branch:
  `wt switch --create <type>/<slug>`; merge with `wt merge` the same day; `wt remove` after.
  jj is colocated in the primary worktree only (jj cannot initialise inside a git worktree).
- **Tests first.** A bug fix starts with a committed failing test. Never delete, skip or weaken a
  test to go green. Tests run offline with no credentials; model calls use the `fake` provider.
- **Gate.** `just check` (lint, tests, leak scan) before every commit and push, gated with `if …;
  then …; else exit 1; fi`, never an `||` chain. There is no hosted CI.
- **Commits.** Subject `type(scope): imperative lowercase description`, 50 characters or fewer,
  no trailing dot; types `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `chore`
  (the repo's commit-msg hook enforces this). Reference an issue in the body (`Refs #12`). Body:
  `Problem:` and `Solution:` paragraphs. Preserve unrelated dirty files.
- **Pushes and PRs** need the owner's say-so. PR bodies are public: the leak-scan rules apply.
- **Decisions.** Read the ADR index before changing architecture. Draft new ADRs as Proposed
  (`just adr-new "…"`); only the owner accepts. Session reasoning goes in deciduous, following
  the [deciduous tutorial](https://deciduous.dev/tutorial/) in its no-server mode.

## Design rules

- **Contracts are runtime-neutral.** The CLI contract, schemas and acceptance suite define
  behaviour; an implementation never adds a capability the CLI lacks.
- **The core is pure.** `decide` and `transition` do no I/O. State is the fold of events.
- **Domain packs are data.** New behaviour for a domain is a pack change first; core code only when
  a pack cannot express it, and then through a generic field.
- **State lives outside the repo** in `$COS_HOME`. Fixtures are synthetic.
- **Portability.** Work-only parts (automation-server sync, model-gateway routing, work packs)
  belong in the private repo that adopts this core, not here.

## Constraints

- Line length 100 in docs and code.
- Shell must be portable between macOS and Linux (no `sed -i ''`, no `date -v`), except in
  one-off local commands.
- Identifiers use underscores; files and infrastructure names use hyphens.
