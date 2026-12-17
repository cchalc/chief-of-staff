#!/usr/bin/env bats
# The domain-pack schema accepts the reference pack and rejects packs that break its rules. Each
# bad pack is the hello pack with one change, so a failure points at exactly one rule.

setup() {
  root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  schema="$root/schemas/domain-pack.schema.json"
  hello="$root/domains/hello/domain.yaml"
}

# variant <sed expression>: the hello pack with one edit, written to a temp file.
variant() {
  local file="$BATS_TEST_TMPDIR/pack.yaml"
  sed -e "$1" "$hello" > "$file"
  if cmp -s "$file" "$hello"; then
    echo "variant: the edit '$1' changed nothing" >&2
    return 1
  fi
  echo "$file"
}

valid() { run check-jsonschema --schemafile "$schema" "$1"; [ "$status" -eq 0 ]; }
invalid() { run check-jsonschema --schemafile "$schema" "$1"; [ "$status" -ne 0 ]; }

@test "the schemas are valid JSON Schema" {
  run check-jsonschema --check-metaschema "$root"/schemas/*.schema.json
  [ "$status" -eq 0 ]
}

@test "the hello pack is valid" {
  valid "$hello"
}

@test "an unknown station kind is rejected" {
  invalid "$(variant 's/kind: agent/kind: robot/')"
}

@test "an agent station without a prompt is rejected" {
  invalid "$(variant '/prompt: /d')"
}

@test "a gate station without an ask is rejected" {
  invalid "$(variant '/ask: /d')"
}

@test "an agent approver is rejected" {
  invalid "$(variant 's/approvers: \[owner\]/approvers: [agent_bot]/')"
}

@test "a reserved station id is rejected" {
  invalid "$(variant 's/- id: draft/- id: done/')"
}

@test "an unknown mode is rejected" {
  invalid "$(variant 's/^mode: enforce/mode: turbo/')"
}

@test "an unknown top-level field is rejected" {
  invalid "$(variant 's/^version: 1/version: 1\nsecret_sauce: true/')"
}

@test "a transition on an unknown outcome is rejected" {
  invalid "$(variant 's/on: completed/on: finished/')"
}

@test "too many attempts is rejected" {
  invalid "$(variant 's/max_attempts: 3/max_attempts: 50/')"
}

@test "a malformed cron is rejected" {
  invalid "$(variant 's/cron: "\* \* \* \* \*"/cron: "every minute"/')"
}
