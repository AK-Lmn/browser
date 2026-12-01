#!/bin/sh
# Smoke test: speak MCP to engine/mcp.ts over stdio.
# The last block drives the real page in the running browser app and needs Tools > Agent Control switched on
# (or the app started with BROWSER_AGENT_CONTROL=1); with it off those calls answer isError "Agent Control is off".
cd "$(dirname "$0")"
URL=${MCP_TEST_URL:-https://example.com}
# page calls run one after another (the server handles requests concurrently and they share one tab), so pause after each
call() { printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s}}\n' "$1" "$2" "$3"; sleep ${MCP_TEST_GAP:-4}; }
{
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}'
printf '%s\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
printf '%s\n' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
printf '%s\n' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search","arguments":{"query":"bun javascriptcore"}}}'
printf '%s\n' '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"fetch_page","arguments":{"url":"https://example.com"}}}'
printf '%s\n' '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"browser_stats","arguments":{}}}'
# real page tools (Agent Control)
call 9 enable_agent_control '{}'
call 10 list_tabs '{}'
call 11 get_dom_outline "{\"url\":\"$URL\"}"
call 12 query_selector '{"role":"link","name":"Learn"}'
call 13 accessibility_snapshot '{}'
call 14 wait_for '{"text":"Example Domain","timeout_ms":3000}'
call 15 assert_text_or_state '{"checks":[{"title_contains":"Example"},{"url_matches":"example"}]}'
call 16 get_console_and_network '{}'
call 17 fill_form '{"fields":{"#nope":"x"}}'
call 18 click '{"role":"link","name":"Learn more"}'
sleep ${MCP_TEST_WAIT:-25}
} | ~/.bun/bin/bun engine/mcp.ts
