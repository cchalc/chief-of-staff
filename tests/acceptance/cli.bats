#!/usr/bin/env bats
# Packs, intake, status and events. Contract: docs/cli-contract.md.

load helpers
setup() { setup_cos; }

@test "domains lists the hello pack with its default mode" {
  run --separate-stderr cos domains
  [ "$status" -eq 0 ]
  [ "$(jq -r '.domains[] | select(.name == "hello") | .mode' <<< "$output")" = enforce ]
}

@test "intake creates a ready item at the start station" {
  run --separate-stderr cos intake hello --payload '{"note": "hi"}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<< "$output")" = ready ]
  [ "$(jq -r .station <<< "$output")" = draft ]
  id=$(jq -r .item_id <<< "$output")
  [ "$(cos events "$id" | jq -r '.events | length')" -eq 1 ]
  [ "$(cos events "$id" | jq -r '.events[0].type')" = item.received ]
  [ "$(cos events "$id" | jq -r '.events[0].actor')" = human:cli ]
  [ "$(cos events "$id" | jq -r '.events[0].payload.note')" = hi ]
}

@test "intake reads the payload from stdin" {
  run --separate-stderr bash -c 'echo "{\"note\": \"from stdin\"}" | "$COS_BIN" intake hello --payload -'
  [ "$status" -eq 0 ]
  id=$(jq -r .item_id <<< "$output")
  [ "$(cos events "$id" | jq -r '.events[0].payload.note')" = "from stdin" ]
}

@test "an invalid payload exits 7 with a JSON error and creates nothing" {
  run --separate-stderr cos intake hello --payload '{"wrong": 1}'
  [ "$status" -eq 7 ]
  [ -z "$output" ]
  [ "$(jq -r .error.code <<< "$stderr")" = invalid ]
  [ "$(cos status | jq -r '.items | length')" -eq 0 ]
}

@test "an unknown domain exits 3" {
  run --separate-stderr cos intake nowhere --payload '{"note": "hi"}'
  [ "$status" -eq 3 ]
  [ "$(jq -r .error.code <<< "$stderr")" = not_found ]
}

@test "status of an unknown item exits 3" {
  run --separate-stderr cos status no-such-item
  [ "$status" -eq 3 ]
}

@test "a pack with a transition to an undeclared station makes every pack command exit 7" {
  mkdir -p "$BATS_TEST_TMPDIR/packs/bad"
  sed -e 's/^name: hello$/name: bad/' -e 's/to: approve }/to: nowhere }/' \
    "$REPO_ROOT/domains/hello/domain.yaml" > "$BATS_TEST_TMPDIR/packs/bad/domain.yaml"
  export COS_DOMAIN_PATHS="$REPO_ROOT/domains:$BATS_TEST_TMPDIR/packs"
  run --separate-stderr cos domains
  [ "$status" -eq 7 ]
  run --separate-stderr cos intake hello --payload '{"note": "hi"}'
  [ "$status" -eq 7 ]
}

@test "two packs with the same name exit 7" {
  mkdir -p "$BATS_TEST_TMPDIR/packs"
  cp -R "$REPO_ROOT/domains/hello" "$BATS_TEST_TMPDIR/packs/hello"
  export COS_DOMAIN_PATHS="$REPO_ROOT/domains:$BATS_TEST_TMPDIR/packs"
  run --separate-stderr cos domains
  [ "$status" -eq 7 ]
}

@test "the store is created from schemas/store.sql at version 1" {
  intake_hello > /dev/null
  [ "$(sql 'PRAGMA user_version')" -eq 1 ]
  [ "$(sql "SELECT count(*) FROM sqlite_master WHERE name = 'events_once'")" -eq 1 ]
}
