#!/usr/bin/env bats
# The daemon: REST surface, scheduled ticks and crash recovery. Contract: docs/cli-contract.md#cos-daemon.

load helpers
setup() { setup_cos; }
teardown() { stop_daemon; }

@test "the daemon prints a ready line and answers health" {
  start_daemon
  [ "$(head -1 "$DAEMON_OUT" | jq -r .port)" -eq "$COS_PORT" ]
  [ "$(api /v1/health | jq -r .ok)" = true ]
}

@test "REST intake and status follow the CLI contract" {
  export COS_TICK_INTERVAL_MS=200
  start_daemon
  [ "$(api_status /v1/items -X POST -H 'content-type: application/json' \
    -d '{"domain": "hello", "payload": {"note": "via rest"}}')" -eq 201 ]
  id=$(api /v1/items | jq -r '.items[0].item_id')
  wait_for "[ \"\$(api /v1/items/$id | jq -r .state)\" = waiting_gate ]" 10
  [ "$(api "/v1/items/$id/events" | jq -r '.events[0].payload.note')" = "via rest" ]
  [ "$(api /v1/gates | jq -r '.gates[0].item_id')" = "$id" ]
  [ "$(api_status /v1/items/no-such-item)" -eq 404 ]
}

@test "REST cannot answer a gate" {
  export COS_TICK_INTERVAL_MS=200
  start_daemon
  id=$(intake_hello)
  wait_for "[ \"\$(state_of $id)\" = waiting_gate ]" 10
  for path in "/v1/gates/$id/approve" "/v1/items/$id/approve" "/v1/gates/$id"; do
    code=$(api_status "$path" -X POST -H 'content-type: application/json' -d '{"as": "owner"}')
    [ "$code" -ge 400 ]
  done
  [ "$(state_of "$id")" = waiting_gate ]
}

@test "a daemon killed mid-step resumes without a second completion" {
  export COS_TICK_INTERVAL_MS=200
  id=$(intake_hello)
  COS_FAKE_DELAY_MS=5000 start_daemon
  wait_for "[ \"\$(count_events '$id' station.started draft)\" -ge 1 ]" 10
  kill -9 "$DAEMON_PID"
  wait "$DAEMON_PID" 2>/dev/null || true
  DAEMON_PID=""
  [ "$(count_events "$id" station.completed draft)" -eq 0 ]

  start_daemon
  wait_for "[ \"\$(state_of $id)\" = waiting_gate ]" 20
  [ "$(count_events "$id" station.completed draft)" -eq 1 ]
  [ "$(count_events "$id" station.abandoned draft)" -eq 1 ]
  [ "$(cos status "$id" | jq -r .attempts.draft)" -eq 2 ]
  run --separate-stderr cos verify
  [ "$status" -eq 0 ]
}
