# Chief of Staff recipes. Settings come from .env.local (gitignored; names in .env.example).

set shell := ["bash", "-euo", "pipefail", "-c"]
set dotenv-load
set dotenv-filename := ".env.local"
# The file wins over inherited variables, so an agent started elsewhere still uses this worktree's
# settings.
set dotenv-override
set positional-arguments

# Show the recipes
default:
    @just --list

# === GATE ===

# Lint shell scripts, check the JSON Schemas, and validate every domain pack against its schema
lint:
    shellcheck scripts/*.sh
    check-jsonschema --check-metaschema schemas/*.schema.json
    check-jsonschema --schemafile schemas/domain-pack.schema.json domains/*/domain.yaml

# Run the offline repo tests (no credentials, no network)
test:
    bats tests/repo

# Scan tracked files and unpushed commit messages for anything that must not be public
leak-scan:
    bash scripts/leak-scan.sh

# There is no hosted CI, so this is the gate. Run it before every commit and push.
# Run the full gate: lint, offline tests, leak scan
check: lint test leak-scan

# === RUNTIME ===

# Run the black-box acceptance suite against a cos binary (COS_BIN=path/to/cos)
acceptance:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ -z "${COS_BIN:-}" ]; then
      echo "acceptance: set COS_BIN to the cos binary under test" >&2
      exit 2
    fi
    bats tests/acceptance

# === DECISIONS ===

# Create the next ADR from the template: just adr-new "Use SQLite for the event log"
adr-new title:
    bash scripts/adr-new.sh "$1"
