# chief-of-staff

> A personal admin-task factory: work items move through declared stations and human approval
> gates, across pluggable life domains.

## Table of contents

- [Background](#background)
- [Install](#install)
- [Usage](#usage)
- [Design](#design)
- [Contributing](#contributing)
- [License](#license)

## Background

Life admin (bills, renewals, appointments, project backlogs) is a stream of small items that each
need a few steps and, often, a decision from you. This project treats that stream like a factory:

- A **domain pack** (plain YAML) declares the stations an item passes through: code steps,
  scripts, model calls, and **gates** where only a human can approve.
- A local **daemon** ticks on a schedule, and every change is an append-only, hash-chained
  **event**, so the history survives crashes and can be audited.
- **Controls fail closed**: a kill switch, modes (`shadow`, `log`, `enforce`) and spend caps.
- Agent sessions (Claude Code, pi, scheduled automations) drive it through one CLI, `cos`, or an
  MCP server or localhost REST API that map onto the same operations.

Status: foundation and contracts are done; the runtime (Elixir/OTP or Effect TS) is being chosen by
a spike. See [ADR-0003](docs/adr/0003-runtime-chosen-by-spike.md).

## Install

Requirements: [Nix](https://nixos.org/) with [devenv](https://devenv.sh/), and
[direnv](https://direnv.net/). Optional: [worktrunk](https://github.com/max-sixty/worktrunk)
(`wt`), [jj](https://jj-vcs.github.io/jj/), and [deciduous](https://deciduous.dev/).

```sh
git clone <this repo> chief-of-staff
cd chief-of-staff
cp .env.example .env.local   # optional settings, never committed
direnv allow                 # builds the devenv shell on first run
just check                   # lint, tests, leak scan
```

To keep your own private words out of the repo (an employer, clients, internal tools), list them
one per line in `.leak-terms.local` (gitignored) and set `COS_LEAK_TERMS_REQUIRED=1` in
`.env.local`. The leak scan then refuses any tracked file, file name or unpushed commit message
that contains one.

## Usage

```sh
just              # list recipes
just check        # the gate: run before every commit
just adr-new "Decision as a sentence"
COS_BIN=path/to/cos just acceptance   # run the black-box suite against an implementation
```

The `cos` commands are specified in [`docs/cli-contract.md`](docs/cli-contract.md).

## Design

- [ADR index](docs/adr/README.md)
- [Glossary](CONTEXT.md)
- [Agent guide](AGENTS.md)

## Contributing

This is a personal project, but issues and ideas are welcome. Read [`AGENTS.md`](AGENTS.md) and
[`REVIEW.md`](REVIEW.md) first; `just check` must pass.

## License

[Apache-2.0](LICENSE)
