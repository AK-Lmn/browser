#!/bin/sh
# Smoke test: speak MCP to engine/mcp.ts over stdio.
cd "$(dirname "$0")"
{
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}'
printf '%s\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
printf '%s\n' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
printf '%s\n' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search","arguments":{"query":"bun javascriptcore"}}}'
printf '%s\n' '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"fetch_page","arguments":{"url":"https://example.com"}}}'
printf '%s\n' '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"browser_stats","arguments":{}}}'
sleep 6
} | ~/.bun/bin/bun engine/mcp.ts
