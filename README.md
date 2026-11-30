# browser

A lightweight browser for simple pages and for AI agents, with an escape hatch to the system webview. Status: design only. Nothing here is built or benchmarked yet.

## Vision

One small static binary that can fetch a page, run its JavaScript, and dump it as HTML, Markdown, PNG or PDF. A tabbed UI comes after that. It is not a Chrome replacement.

## Why lightweight

- JS engine: QuickJS-ng (MIT, about 1 MB, ES2023) instead of V8 (20-40 MB or more, heavy build, unstable embedding API).
- Rendering: reuse html5ever and a CSS parser, with a small own block/inline/flex layout. No from-scratch full engine.
- Compatibility: an optional "full compat" mode hands the page to the OS webview (WKWebView, WebKitGTK).
- Discipline borrowed from vercel-labs/fx: CI budgets for startup time and binary size, MCP server, single binary.

## Honest limits

- vercel-labs/fx is a Zig terminal coding agent, not a browser. It is the methodology model (layout, docs, tests, size budget, scope discipline), not code: no fx code is used. See [PLAYBOOK.md](PLAYBOOK.md).
- QuickJS has no JIT, so it is roughly 20-50x slower than V8 on hot loops (estimate, not measured), and it has no WebAssembly. A separate runtime (wasmi or wasm3) is needed, and Wasm is interpreted.
- Not realistic soon: full CSS grid fidelity, JIT-class JS speed, video/DRM, WebGL/WebGPU, a real extension store, Chrome-level compatibility.
- The linux2wasm/unkernel sandbox is a stretch goal. unkernel is GPL-2.0, so keep it a separate add-on.

## Docs

- [PLAYBOOK.md](PLAYBOOK.md) what fx teaches us about starting
- [AGENTS.md](AGENTS.md) rules for agents
- [ARCHITECTURE.md](ARCHITECTURE.md)
- [ICE.md](ICE.md) prioritised features
- [ROADMAP.md](ROADMAP.md)
- [RESEARCH.md](RESEARCH.md) sources and what was not verified

## Dev

    bun test

## MCP server

`engine/mcp.ts` is a zero-dependency MCP server (stdio). Tools: `fetch_page`, `search` (search.flisk.si), `open_in_browser` (opens a tab in the Mac app via the `flisk-browser://` URL scheme), `browser_stats`. Smoke test: `./mcp-test.sh`. Add to Claude Code: `claude mcp add browser -- bun /path/to/browser/engine/mcp.ts` (or run `claude` in this repo; `.mcp.json` is included).
