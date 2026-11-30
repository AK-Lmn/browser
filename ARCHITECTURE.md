# Architecture

Greenfield design. vercel-labs/fx is the methodology model (layout, docs, tests, size budget, scope discipline), not code; see PLAYBOOK.md. All sizes and speeds are from memory or the projects' own claims. Nothing is built or measured.

## Layers (multi-process, so a crash or exploit stays contained)

1. **Shell / UI process (Rust).** Tabs, URL bar, history, bookmarks, settings, permissions. Terminal UI first, then egui or a tiny windowing layer. Also the CLI (`browser fetch URL --dump html|md|pdf|png`), a CDP/WebDriver-BiDi server and an MCP server.
2. **Network process.** HTTP/1.1 and HTTP/2 (hyper or libcurl-style), TLS 1.3 (rustls) with the OS cert store, cookie jar, CORS, cache, proxy, request blocking (Brave-style filter lists), robots.txt in agent mode, optional DoH. Renderers never open sockets.
3. **Renderer process (one per site, sandboxed).** seccomp/Landlock on Linux, sandbox-exec/App Sandbox on macOS. Pipeline: html5ever parse, DOM, CSS parse and cascade, style, layout (block, inline, flex first; grid later; tables), display list, raster (tiny-skia, CPU), compositor in the UI process. Images via image-rs in an isolated helper. Fonts via rustybuzz plus system fallback.
4. **JS engine (in the renderer).** QuickJS-ng with hand-written DOM bindings (Document, Element, events, fetch, XHR, timers, Storage, URL, minimal Canvas 2D) and our own event loop. Partial Web API coverage; heavy SPAs will often fail, hence the webview fallback.
5. **WebAssembly.** wasmi (or wasm3) exposed as `WebAssembly`, inside the renderer sandbox. Interpreted, so slow.
6. **Print to PDF.** Paged-media layout pass (@page, page-break-*, print stylesheet, headers/footers) then a small own PDF writer (subset fonts, vector paths, images, links, outline). Headless `--dump pdf` is the first deliverable.
7. **Wasm Linux sandbox (optional, stretch).** linux2wasm's `startBrowserPod` contract (write/run/read/stop) as the API, with unkernel (Linux 7.x compiled to Wasm) for untrusted extension/userscript code, a devtools shell and agent tools. Native embedding via unkernel-rs (Wasmtime) in an out-of-process worker. Host channels only 9p, vsock/shared memory and a Wisp-style socket proxy through our network process. Never used to render pages. Caveats: GPL-2.0 (ship as a separate add-on), needs JSPI (Safari/Firefox support unchecked), performance and security numbers are the project's own claims, escape resistance unaudited.
8. **Storage and profile.** SQLite for history, bookmarks, cookies. Per-site partitioning, private window, no telemetry by default. Sync much later.

## Engine choice

- Chosen: QuickJS-ng. Rejected: V8 (size, build, unstable API), full JavaScriptCore (large, WebKit-coupled; its LLInt-only build is a possible fallback, flag unverified), Hermes and Duktape.
- Boa (Rust) only if the whole core must be Rust.
- Rendering: html5ever + lightningcss/cssparser + small own layout. Full-compat mode via system webview, as tsubame does. Embedding Servo or Ladybird is the heavy middle option; their sizes were not evaluated.
- Language: Rust for the core (memory safety on hostile input). Zig is a valid alternative following fx, but its HTML/CSS/TLS ecosystem is thinner (not verified).

## Budgets

Following fx: fail CI if cold start to first paint or stripped binary size exceeds a fixed budget. Numbers are set after the first prototype.
