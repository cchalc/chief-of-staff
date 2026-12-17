#!/usr/bin/env bats
# Ticks, stations, gates and caps. Contract: docs/cli-contract.md#item-lifecycle.

load helpers
setup() { setup_cos; }

@test "a tick drafts with the fake provider and opens the gate" {
  id=$(intake_hello "hi")
  run --separate-stderr cos tick
  [ "$status" -eq 0 ]
  [ "$(state_of "$id")" = waiting_gate ]
  [ "$(cos status "$id" | jq -r .station)" = approve ]
  [ "$(cos status "$id" | jq -r .outputs.draft)" = "[fake] ${HELLO_PROMPT}hi" ]
  [ "$(count_events "$id" gate.opened)" -eq 1 ]
}

@test "gate list shows the ask, the shown outputs and the approvers" {
  id=$(intake_hello)
  cos tick > /dev/null
  run --separate-stderr cos gate list
  [ "$status" -eq 0 ]
  [ "$(jq -r '.gates[0].item_id' <<< "$output")" = "$id" ]
  [ "$(jq -r '.gates[0].ask' <<< "$output")" = "Keep this reply?" ]
  [ "$(jq -r '.gates[0].shows.draft' <<< "$output")" = "[fake] ${HELLO_PROMPT}hi" ]
  [ "$(jq -r '.gates[0].approvers[0]' <<< "$output")" = owner ]
}

@test "an open gate blocks further ticks" {
  id=$(intake_hello)
  cos tick > /dev/null
  before=$(sql "SELECT count(*) FROM events WHERE item_id = '$id'")
  cos tick > /dev/null
  cos tick > /dev/null
  [ "$(sql "SELECT count(*) FROM events WHERE item_id = '$id'")" -eq "$before" ]
  [ "$(state_of "$id")" = waiting_gate ]
}

@test "a human approval finishes the item" {
  id=$(intake_hello)
  cos tick > /dev/null
  run --separate-stderr cos gate approve "$id" --as owner --note "looks good"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<< "$output")" = done ]
  [ "$(cos events "$id" | jq -r '.events[-1].type')" = item.done ]
  [ "$(cos events "$id" | jq -r '[.events[] | select(.type == "gate.answered")][0].actor')" = human:owner ]
}

@test "a human rejection ends the item as rejected" {
  id=$(intake_hello)
  cos tick > /dev/null
  run --separate-stderr cos gate reject "$id" --as owner
  [ "$status" -eq 0 ]
  [ "$(state_of "$id")" = rejected ]
}

@test "an agent cannot answer a gate" {
  id=$(intake_hello)
  cos tick > /dev/null
  run --separate-stderr cos gate approve "$id" --as agent:helper
  [ "$status" -eq 6 ]
  [ "$(jq -r .error.code <<< "$stderr")" = refused ]
  [ "$(state_of "$id")" = waiting_gate ]
  [ "$(count_events "$id" gate.refused)" -eq 1 ]
  [ "$(count_events "$id" gate.answered)" -eq 0 ]
}

@test "COS_AGENT marks the caller as an agent even with a human id" {
  id=$(intake_hello)
  cos tick > /dev/null
  COS_AGENT=1 run --separate-stderr "$COS_BIN" gate approve "$id" --as owner
  [ "$status" -eq 6 ]
  [ "$(state_of "$id")" = waiting_gate ]
}

@test "a human who is not an approver cannot answer a gate" {
  id=$(intake_hello)
  cos tick > /dev/null
  run --separate-stderr cos gate approve "$id" --as stranger
  [ "$status" -eq 6 ]
  [ "$(state_of "$id")" = waiting_gate ]
}

@test "answering an item with no open gate exits 3" {
  id=$(intake_hello)
  run --separate-stderr cos gate approve "$id" --as owner
  [ "$status" -eq 3 ]
}

@test "a failing station is retried up to max_attempts, then the item fails" {
  id=$(intake_hello)
  export COS_FAKE_FAIL=1
  cos tick > /dev/null
  cos tick > /dev/null
  [ "$(state_of "$id")" = ready ]
  cos tick > /dev/null
  [ "$(state_of "$id")" = failed ]
  [ "$(cos status "$id" | jq -r .attempts.draft)" -eq 3 ]
  [ "$(count_events "$id" station.failed draft)" -eq 3 ]
  cos tick > /dev/null
  [ "$(count_events "$id" station.started draft)" -eq 3 ]
}

@test "every event printed by cos events matches the event schema" {
  id=$(intake_hello)
  cos tick > /dev/null
  cos gate approve "$id" --as owner > /dev/null
  mkdir -p "$BATS_TEST_TMPDIR/ev"
  i=0
  while IFS= read -r ev; do
    printf '%s\n' "$ev" > "$BATS_TEST_TMPDIR/ev/$i.json"
    i=$((i + 1))
  done < <(cos events "$id" | jq -c '.events[]')
  run check-jsonschema --schemafile "$REPO_ROOT/schemas/event.schema.json" "$BATS_TEST_TMPDIR"/ev/*.json
  [ "$status" -eq 0 ]
}
