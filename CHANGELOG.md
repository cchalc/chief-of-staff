# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), and the project will use
[Semantic Versioning](https://semver.org/) once it has a release.

## [Unreleased]

### Added

- Foundation: devenv + direnv shell, worktrunk hooks, `just check` gate (shellcheck, schema checks,
  bats tests, leak scan of files and unpushed commit messages).
- Agent guide (`AGENTS.md`), glossary (`CONTEXT.md`), review guide (`REVIEW.md`), and five agent
  behaviors: public-repo-hygiene, fail-closed-controls, human-only-gates, decision-recording,
  commit-early-often.
- ADRs 0001 (record decisions), 0002 (functional core, event log, CLI-first shells) and 0003
  (runtime chosen by spike, Proposed).
- Contracts: `cos` CLI contract, domain-pack and event JSON Schemas, the `hello` reference pack,
  and the black-box acceptance suite.
- deciduous 1.2.0 (stock `init --claude --no-server`): decision graph in `.deciduous/graph.json`,
  Claude Code commands and hooks, and its MCP server in `.mcp.json`.
- Runtime spike results: the scorecard is filled in for the Elixir/OTP and Effect TS variants (both
  46/46), and ADR-0003 has the results and recommends Effect 4 on Bun (still Proposed).
- ADR-0004 (Proposed): Jido orchestrates one agent per factory, with state rebuilt from the event
  log.

### Changed

- ADR-0003 is Accepted: the owner chose Elixir/OTP over the scored recommendation. Bun is removed
  from the dev shell.
