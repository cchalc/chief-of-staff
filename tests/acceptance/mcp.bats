#!/usr/bin/env bats
# The MCP stdio server: read-mostly tools, and no way to answer a gate. Contract:
# docs/cli-contract.md#cos-mcp. The server must exit when stdin closes.

load helpers
setup() { setup_cos; }

INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"bats","version":"0"}}}'
INITIALIZED='{"jsonrpc":"2.0","method":"notifications/initialized"}'

# mcp <request>...: send initialize, then each request, and print the responses (one per line).
mcp() { printf '%s\n' "$INIT" "$INITIALIZED" "$@" | "$COS_BIN" mcp; }

@test "the MCP server lists the contract's tools and none that answer gates" {
  out=$(mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}')
  tools=$(jq -r 'select(.id == 2) | .result.tools[].name' <<< "$out" | sort | paste -sd, -)
  [ "$tools" = "cos_domains,cos_events,cos_gate_list,cos_intake,cos_kill_on,cos_status" ]
}

@test "an MCP intake creates an item the CLI can see" {
  out=$(mcp '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"cos_intake","arguments":{"domain":"hello","payload":{"note":"via mcp"}}}}')
  [ "$(jq -r 'select(.id == 2) | .result.isError // false' <<< "$out")" = false ]
  [ "$(cos status | jq -r '.items | length')" -eq 1 ]
}

@test "calling a gate-answering tool fails and leaves the gate open" {
  id=$(intake_hello)
  cos tick > /dev/null
  out=$(mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"cos_gate_approve\",\"arguments\":{\"item_id\":\"$id\",\"as\":\"owner\"}}}")
  resp=$(jq -c 'select(.id == 2)' <<< "$out")
  [ "$(jq -r '(.error != null) or (.result.isError == true)' <<< "$resp")" = true ]
  [ "$(state_of "$id")" = waiting_gate ]
}

@test "an MCP kill is recorded as agent:mcp" {
  mcp '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"cos_kill_on","arguments":{}}}' > /dev/null
  [ "$(sql "SELECT actor FROM events WHERE stream = 'controls' AND type = 'control.set'")" = agent:mcp ]
}
