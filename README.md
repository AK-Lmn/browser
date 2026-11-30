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

- vercel-labs/fx is a Zig terminal coding agent, not a browser. Nothing was forked. Only its engineering style is reused.
- QuickJS has no JIT, so it is roughly 20-50x slower than V8 on hot loops (estimate, not measured), and it has no WebAssembly. A separate runtime (wasmi or wasm3) is needed, and Wasm is interpreted.
- Not realistic soon: full CSS grid fidelity, JIT-class JS speed, video/DRM, WebGL/WebGPU, a real extension store, Chrome-level compatibility.
- The linux2wasm/unkernel sandbox is a stretch goal. unkernel is GPL-2.0, so keep it a separate add-on.

## Docs

- [ARCHITECTURE.md](ARCHITECTURE.md)
- [ICE.md](ICE.md) prioritised features
- [ROADMAP.md](ROADMAP.md)
- [RESEARCH.md](RESEARCH.md) sources and what was not verified

## Dev

    bun test
