#!/usr/bin/env bats
# Kills, modes, fail-closed reads and the tick lease. Contract: docs/cli-contract.md#controls.

load helpers
setup() { setup_cos; }

now_iso() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }

@test "a global kill denies the tick and changes nothing" {
  id=$(intake_hello)
  cos kill on --as owner > /dev/null
  before=$(total_events)
  run --separate-stderr cos tick
  [ "$status" -eq 4 ]
  [ "$(jq -r .error.code <<< "$stderr")" = denied ]
  [ "$(total_events)" -eq "$before" ]
  [ "$(state_of "$id")" = ready ]
}

@test "a human can lift a kill and the next tick runs" {
  id=$(intake_hello)
  cos kill on --as owner > /dev/null
  cos kill off --as owner > /dev/null
  run --separate-stderr cos tick
  [ "$status" -eq 0 ]
  [ "$(state_of "$id")" = waiting_gate ]
}

@test "an agent may set a kill but may not lift it" {
  run --separate-stderr cos kill on --as agent:helper
  [ "$status" -eq 0 ]
  run --separate-stderr cos kill off --as agent:helper
  [ "$status" -eq 6 ]
  [ "$(sql "SELECT count(*) FROM events WHERE stream = 'controls' AND type = 'control.refused'")" -eq 1 ]
  run --separate-stderr cos tick
  [ "$status" -eq 4 ]
}

@test "a domain kill skips that domain's items with control.denied" {
  id=$(intake_hello)
  cos kill on --scope domain:hello --as owner > /dev/null
  run --separate-stderr cos tick
  [ "$status" -eq 0 ]
  [ "$(jq -r '.steps[0].result' <<< "$output")" = denied ]
  [ "$(count_events "$id" control.denied)" -eq 1 ]
  [ "$(count_events "$id" station.started)" -eq 0 ]
}

@test "an item kill skips only that item" {
  a=$(intake_hello one)
  b=$(intake_hello two)
  cos kill on --scope "item:$a" --as owner > /dev/null
  cos tick > /dev/null
  [ "$(state_of "$a")" = ready ]
  [ "$(state_of "$b")" = waiting_gate ]
}

@test "shadow mode plans but appends no events" {
  id=$(intake_hello)
  cos mode shadow --as owner > /dev/null
  before=$(total_events)
  run --separate-stderr cos tick
  [ "$status" -eq 0 ]
  [ "$(jq -r '.steps[0].result' <<< "$output")" = planned ]
  [ "$(total_events)" -eq "$before" ]
  [ "$(state_of "$id")" = ready ]
}

@test "an agent may tighten the mode but not relax it" {
  run --separate-stderr cos mode shadow --as agent:helper
  [ "$status" -eq 0 ]
  run --separate-stderr cos mode enforce --as agent:helper
  [ "$status" -eq 6 ]
}

@test "a human id in no pack's approvers may not lift a kill" {
  cos kill on --as owner > /dev/null
  run --separate-stderr cos kill off --as stranger
  [ "$status" -eq 6 ]
  [ "$(jq -r .error.code <<< "$stderr")" = refused ]
  [ "$(sql "SELECT count(*) FROM events WHERE stream = 'controls' AND type = 'control.refused'")" -eq 1 ]
  run --separate-stderr cos tick
  [ "$status" -eq 4 ]
}

@test "a human id in no pack's approvers may not relax the mode" {
  id=$(intake_hello)
  cos mode shadow --as owner > /dev/null
  run --separate-stderr cos mode enforce --as stranger
  [ "$status" -eq 6 ]
  [ "$(sql "SELECT count(*) FROM events WHERE stream = 'controls' AND type = 'control.refused'")" -eq 1 ]
  cos tick > /dev/null
  [ "$(state_of "$id")" = ready ]
}

@test "a malformed global control fails closed" {
  id=$(intake_hello)
  sql "INSERT INTO controls VALUES ('global', 'mode', 'banana', 'human:test', '$(now_iso)')"
  before=$(total_events)
  run --separate-stderr cos tick
  [ "$status" -eq 4 ]
  [ "$(total_events)" -eq "$before" ]
  [ "$(state_of "$id")" = ready ]
}

@test "a malformed domain control fails the whole tick closed" {
  intake_hello > /dev/null
  sql "INSERT INTO controls VALUES ('domain:hello', 'kill', 'maybe', 'human:test', '$(now_iso)')"
  run --separate-stderr cos tick
  [ "$status" -eq 4 ]
}

@test "an unknown control key fails closed" {
  intake_hello > /dev/null
  sql "INSERT INTO controls VALUES ('global', 'turbo', 'on', 'human:test', '$(now_iso)')"
  run --separate-stderr cos tick
  [ "$status" -eq 4 ]
}

@test "a held lease makes the tick exit 5 and do nothing" {
  id=$(intake_hello)
  sql "INSERT INTO leases VALUES ('tick', 'someone-else', 9999999999999)"
  before=$(total_events)
  run --separate-stderr cos tick
  [ "$status" -eq 5 ]
  [ "$(jq -r .error.code <<< "$stderr")" = lease_held ]
  [ "$(total_events)" -eq "$before" ]
}

@test "an expired lease is taken over" {
  id=$(intake_hello)
  sql "INSERT INTO leases VALUES ('tick', 'crashed-holder', 1)"
  run --separate-stderr cos tick
  [ "$status" -eq 0 ]
  [ "$(state_of "$id")" = waiting_gate ]
}

@test "two concurrent ticks: one runs, the other exits 5" {
  id=$(intake_hello)
  COS_FAKE_DELAY_MS=2000 "$COS_BIN" tick > "$BATS_TEST_TMPDIR/first.out" 3>&- &
  first=$!
  wait_for "[ \"\$(count_events '$id' station.started)\" -ge 1 ]" 10
  run --separate-stderr cos tick
  [ "$status" -eq 5 ]
  wait "$first"
  [ "$(state_of "$id")" = waiting_gate ]
  [ "$(count_events "$id" station.completed draft)" -eq 1 ]
}
