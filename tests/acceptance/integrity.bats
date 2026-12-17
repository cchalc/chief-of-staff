#!/usr/bin/env bats
# The hash chain and the store's invariants. Contract: docs/cli-contract.md#hash-chain.

load helpers
setup() { setup_cos; }

hash_cmd() { if command -v sha256sum > /dev/null; then sha256sum; else shasum -a 256; fi; }

run_flow() {
  id=$(intake_hello)
  cos tick > /dev/null
  cos gate approve "$id" --as owner > /dev/null
}

@test "verify passes after a full flow" {
  run_flow
  run --separate-stderr cos verify
  [ "$status" -eq 0 ]
  [ "$(jq -r .ok <<< "$output")" = true ]
}

@test "each stored hash matches an independent computation of the contract" {
  run_flow
  while IFS= read -r row; do
    expected=$(jq -r .hash <<< "$row")
    actual=$(jq -j '[.prev_hash // "", .stream, .item_id // "", .domain // "", .type,
      .station // "", (if .attempt == null then "" else (.attempt | tostring) end), .payload,
      .actor, .at] | join("\n")' <<< "$row" | hash_cmd | cut -d' ' -f1)
    [ "$actual" = "$expected" ]
  done < <(sqlite3 -json "$DB" "SELECT * FROM events ORDER BY seq" | jq -c '.[]')
}

@test "each event links to the previous event in its stream" {
  run_flow
  broken=$(sql "SELECT count(*) FROM events e WHERE e.prev_hash IS NOT
    (SELECT p.hash FROM events p WHERE p.stream = e.stream AND p.seq < e.seq ORDER BY p.seq DESC LIMIT 1)")
  [ "$broken" -eq 0 ]
}

@test "a tampered payload fails verify with exit 8" {
  run_flow
  sql "UPDATE events SET payload = '{\"note\": \"forged\"}' WHERE type = 'item.received'"
  run --separate-stderr cos verify
  [ "$status" -eq 8 ]
  [ "$(jq -r .error.code <<< "$stderr")" = integrity ]
}

@test "the store refuses a second completion of the same station" {
  run_flow
  run sql "INSERT INTO events (stream, item_id, domain, type, station, attempt, payload, actor, at, hash)
    SELECT stream, item_id, domain, type, station, attempt + 1, payload, actor, at, hash
    FROM events WHERE type = 'station.completed' LIMIT 1"
  [ "$status" -ne 0 ]
}
