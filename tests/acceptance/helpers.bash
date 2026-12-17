# Shared setup for the black-box `cos` suite. Every test gets a fresh COS_HOME, the repo's public
# packs, the offline fake model provider, and a short lease TTL. See docs/cli-contract.md.

bats_require_minimum_version 1.5.0

setup_cos() {
  if [ -z "${COS_BIN:-}" ]; then
    echo "COS_BIN is not set; run: COS_BIN=path/to/cos just acceptance" >&2
    return 1
  fi
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export COS_HOME="$BATS_TEST_TMPDIR/home"
  export COS_DOMAIN_PATHS="$REPO_ROOT/domains"
  export COS_MODEL_PROVIDER=fake
  export COS_LEASE_TTL_S=2
  export COS_PORT=$((20000 + RANDOM % 20000))
  unset COS_AGENT COS_FAKE_DELAY_MS COS_FAKE_FAIL COS_TICK_INTERVAL_MS
  DB="$COS_HOME/cos.db"
  HELLO_PROMPT="Write a one-line friendly reply to this note: "
}

cos() { "$COS_BIN" "$@"; }

# intake_hello [note]: create a hello item and print its id.
intake_hello() {
  local note="${1:-hi}"
  cos intake hello --payload "{\"note\": \"$note\"}" | jq -r .item_id
}

# sql <query>: run a query against the store and print the result.
sql() { sqlite3 "$DB" "$1"; }

# count_events <item_id|''> <type> [station]: events of a type for an item ('' = all streams).
count_events() {
  local where="type = '$2'"
  [ -n "$1" ] && where="$where AND item_id = '$1'"
  [ -n "${3:-}" ] && where="$where AND station = '$3'"
  sql "SELECT count(*) FROM events WHERE $where"
}

total_events() { sql "SELECT count(*) FROM events"; }

state_of() { cos status "$1" | jq -r .state; }

# wait_for <shell condition> <seconds>
wait_for() {
  local deadline=$((SECONDS + $2))
  until eval "$1"; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "timed out after $2s waiting for: $1" >&2
      return 1
    fi
    sleep 0.2
  done
}

# Daemon control. Background jobs must close fd 3 or bats waits for them forever.
start_daemon() {
  DAEMON_OUT="$BATS_TEST_TMPDIR/daemon.$RANDOM.out"
  "$COS_BIN" daemon >"$DAEMON_OUT" 2>"$DAEMON_OUT.err" 3>&- &
  DAEMON_PID=$!
  wait_for "grep -q '\"ready\"' '$DAEMON_OUT'" 15
}

stop_daemon() {
  if [ -n "${DAEMON_PID:-}" ]; then
    kill "$DAEMON_PID" 2>/dev/null || true
    wait "$DAEMON_PID" 2>/dev/null || true
    DAEMON_PID=""
  fi
}

api() { curl -s "http://127.0.0.1:$COS_PORT$1" "${@:2}"; }
api_status() { curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$COS_PORT$1" "${@:2}"; }
