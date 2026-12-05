# browser

A lightweight browser for simple pages and AI agents, with an escape hatch to the system webview. Today it is a macOS app (`mac/`, Swift and WKWebView) plus a Bun reader and a stdio MCP server (`engine/`). The native engine described below is still planned.

## Shipped today

- Mac app: vertical sidebar tabs, command bar and palette, pinned tabs, spaces, profiles, split-view layouts, terminal pane, Agent Control (opt-in).
- Bun reader: static fetch, strip and restyle on 127.0.0.1:7777, as the light preview.
- MCP server: the tools that `tools/list` returns in `engine/mcp.ts`, including page tools that drive the Mac app when Agent Control is on.
- Interface languages: one catalog per language in `mac/i18n/` (see `mac/i18n/README.md`).

The details and limits are in Status below.

## Status

Checked in the source and by running `bun test`:

- **Mac app** (`mac/`): tabs, spaces, profiles, terminal pane, passkey fallback, Agent Control (opt-in) and many interface languages (most machine-translated and unreviewed, see `mac/i18n/README.md`). Built from source with `mac/build.sh`. The build and the Swift self-tests need macOS (`mac/build.sh`, `mac/selftest.sh`).
- **Bun reader** (`engine/engine.ts`, `engine/reader.ts`): static fetch, strip and restyle on 127.0.0.1:7777. It is the light preview in the parallel engine, and it never runs page JavaScript.
- **MCP server** (`engine/mcp.ts`): `fetch_page`, `search`, `open_in_browser`, `browser_stats`, and the page tools when Agent Control is on.
- **Terminal pane** (`engine/term.ts`, vendored xterm.js in `engine/vendor/`).
- **Tests**: `bun test` runs every engine test and passes (checked on Bun 1.4.4, Linux). Run it for the current count. The Swift self-tests need macOS (`mac/selftest.sh`).

Planned, not built: the multi-process native engine (Rust core, html5ever, QuickJS-ng, own layout and PDF writer), the `browser fetch --dump html|md|png|pdf` CLI, the networking process, the OS sandbox and the CI size and startup budgets. See [ROADMAP.md](ROADMAP.md) and [ARCHITECTURE.md](ARCHITECTURE.md). `src/` holds only a stub entry point (`src/index.ts`, which prints a version).

## Requirements

- macOS for the app. The build uses `swiftc` from the Xcode Command Line Tools, plus `codesign` and `PlistBuddy`, which ship with macOS.
- Bun 1.3 or newer. The Mac app starts the reader engine only from `~/.bun/bin/bun`. The terminal pane looks for `bun` on your `PATH` and in several other directories (`searchDirs` in `mac/Agent.swift`), and it needs Bun's pty support. Tested with Bun 1.4.4.
- Git is optional. `build.sh` stamps the short commit SHA into the app version and writes `local` without it.

## Build

From a checkout of this repository:

1. `cd mac`
2. `sh build.sh`

`build.sh` does this:

- compiles every `mac/*.swift` file with `swiftc -O` into `mac/build/browser.app/Contents/MacOS/browser`, weak-linking the Translation framework;
- runs `~/.bun/bin/bun i18n/check.ts` if Bun is installed there, to validate the language catalogs;
- copies `mac/i18n/*.json` into the bundle's `Resources/i18n`;
- writes `Info.plist` (version from `package.json`, build number from the git SHA, bundle id `si.flisk.browser`, URL schemes `flisk-browser`, `http` and `https`);
- ad hoc code-signs the app with no entitlements. Signing with a Developer ID and the passkey entitlement is covered in [Passkeys and profiles](#passkeys-and-profiles-mac-app).

The app finds `engine/` relative to its own executable path, so keep the build inside the checkout (`mac/build/` is what `build.sh` writes).

## Quick start

```sh
git clone https://github.com/flisk-sh/browser
cd browser
bun test                     # engine tests (Bun only)
cd mac && sh build.sh        # build the app (macOS)
open build/browser.app
```

To give an AI agent the MCP tools, add the server to Claude Code with an absolute path (or run `claude` in this repo, which reads `.mcp.json`):

```sh
claude mcp add browser -- bun /absolute/path/to/browser/engine/mcp.ts
```

Page tools need Agent Control, which is off by default. Turn it on in **Tools > Agent Control**, or let the agent call `enable_agent_control`. Smoke test: `./mcp-test.sh`.

## Vision

Goal, not built: one small static binary (the native engine) that can fetch a page, run its JavaScript, and dump it as HTML, Markdown, PNG or PDF. The Mac app already has tabs; a tabbed UI for the native engine comes after that. It is not a Chrome replacement.

## Why lightweight

- JS engine: QuickJS-ng (MIT, about 1 MB, ES2023) instead of V8 (20-40 MB or more, heavy build, unstable embedding API). Sizes are from memory, unverified; see [RESEARCH.md](RESEARCH.md).
- Rendering: reuse html5ever and a CSS parser, with a small own block/inline/flex layout. No from-scratch full engine.
- Compatibility: an optional "full compat" mode hands the page to the OS webview (WKWebView, WebKitGTK).
- Discipline borrowed from vercel-labs/fx: planned CI budgets for startup time and binary size (see [ROADMAP.md](ROADMAP.md)), MCP server, single binary.

## Honest limits

- vercel-labs/fx is a Zig terminal coding agent, not a browser. It is the methodology model (layout, docs, tests, size budget, scope discipline), not code: no fx code is used. See [PLAYBOOK.md](PLAYBOOK.md).
- QuickJS has no JIT, so it is roughly 20-50x slower than V8 on hot loops (estimate, not measured), and it has no WebAssembly. A separate runtime (wasmi or wasm3) is needed, and Wasm is interpreted.
- Not realistic soon: full CSS grid fidelity, JIT-class JS speed, video/DRM, WebGL/WebGPU, a real extension store, Chrome-level compatibility.
- The unkernel Wasm sandbox is a stretch goal. unkernel is GPL-2.0, so keep it a separate add-on.

## Passkeys and profiles (mac app)

Passkeys on every site need an Apple entitlement this build does not have yet; until then a failed passkey prompt offers "Sign in with system browser". Profiles (Option+Cmd+P) isolate cookies and logins, and "Sign in with Flisk" makes one from your account.flisk.si identity. Details and limits: [ARCHITECTURE.md](ARCHITECTURE.md).

Signing for passkeys: `build.sh` adds the restricted entitlement only when `SIGN_ID` (a Developer ID Application identity), `PROFILE` (a `.provisionprofile` that carries the entitlement) and `TEAM_ID` are all set. Template: `mac/browser.entitlements`.

## MCP server

`engine/mcp.ts` is a zero-dependency MCP server (stdio). Tools: `fetch_page` (`url`, optional `js`: `"auto"` default, `true`, `false`) and `search` (search.flisk.si, same `js`), `open_in_browser` (opens a tab in the Mac app via the `flisk-browser://` URL scheme), `browser_stats`, plus tools that drive the real app (WKWebView, so JS-rendered pages work, and far cheaper than screenshots). Every output is capped and says when it is truncated.

`fetch_page` and `search` refuse URLs an agent should not reach: hosts that are or resolve to loopback, private (RFC1918), link-local or cloud metadata (169.254.169.254), CGNAT, multicast or unspecified addresses (IPv4, IPv6 and IPv4-mapped), and names ending `.local`, `.internal` or `.localhost`. The check runs before the request and on each of up to 5 redirect hops, and the error names `BROWSER_ALLOW_PRIVATE_FETCH=1`, which turns it off for one run. The app's own reader and the browser are not affected.

**JS mode.** The Bun reader never runs page JavaScript (Bun can read your files and network, so it is not a place for untrusted code). With `js: "auto"` a page with under 800 characters of text is re-read by rendering it in the app's sandboxed WKWebView through Agent Control (isolated, non-persistent tab, closed afterwards). The text count only includes text inside `p`, `li`, `h1` to `h4`, `td`, `pre`, `blockquote` and `a` elements, so text in `div` or `span` counts as 0. Opening the tab can take up to 20 s. After the page loads, the settle and network-idle waits share `BROWSER_RENDER_TIMEOUT_MS` (8 s default). At most 4 renders run at once, the rest queue: `BROWSER_RENDER_MAX` and the output says `(rendered with JavaScript in the browser app)`. `js: true` forces that and fails clearly if Agent Control is off; `js: false` never renders. If Agent Control is off the static result is kept and the warning says to call `enable_agent_control`, then retry with `js:true`. The reader server on 127.0.0.1:7777 stays static: the app already falls back to WebKit for JS pages.

- Tabs: `list_tabs`, `open_tab {url | html, isolated?}` (a background tab for this agent: not in the sidebar, never takes focus; `isolated` defaults to true and gives it its own non-persistent cookie/localStorage store so parallel agents share nothing; `isolated:false` shares the logged-in profile; capped at 64, `BROWSER_AGENT_MAX_TABS`; idle tabs are reaped after 10 min, `BROWSER_AGENT_IDLE_SEC`), `close_tab`.
- Read a page: `get_dom_outline`, `accessibility_snapshot` (both take `url`: new tab, or navigate `tab`), `query_selector`, `page_text`, `get_storage` (cookies, localStorage, sessionStorage), `get_console_and_network`, `eval` (JSON, capped), `screenshot` (PNG image, only when asked).
- Act and check: `click`, `click_pin {index, shift?, cmd?, key?}` (a real mouse click on pinned tile `index`, 0-based, with shift or cmd held, or Delete; a plain click opens the tab), `fill_form`, `key`, `wait_for`, `assert_text_or_state`, and `run_steps {tab, steps:[{do:'click'|'fill'|'wait'|'assert'|'key'|'text'|'eval', ...}]}` which runs them in one round trip, stops at the first failure and returns a compact trace.
- The app itself: `app_state` (tabs, spaces, layout, popovers and sheets open), `list_controls`, `select_pins {from,to,delete}` (pinned grid shift-select), `press_control {label}` (accessibility label, returns what visibly changed), `menu {path}` (e.g. `Tools>Layout`; Quit is refused).

All page tools take `tab` (an id from `list_tabs` / `open_tab`); with an id they never fall back to the current tab. Requests on the socket run in parallel across tabs and in order within one tab, and replies carry the request id. They need Agent Control: it is off by default, and an agent turns it on by calling `enable_agent_control`, which launches the app if needed and opens `flisk-browser://agent-control?enable=1`. That URL only asks: the app shows one sheet (Allow always / Allow this session / Don't allow) and nothing is enabled without the user's click (one sheet at a time; ignored for 30 s after Don't allow). Allow always is saved and the socket then starts at launch; **Tools > Agent Control** shows and revokes it. Every other tool answers with an error that says to call `enable_agent_control` when the socket is missing. It is off by default because a local process that can reach the socket (`~/Library/Application Support/browser/control.sock`, mode 0600) can read and click inside your logged-in pages. It never reaches private windows. `BROWSER_AGENT_CONTROL=1` turns it on for one run (tests) without saving. With it off the tools answer "Agent Control is off: open the browser app, Tools > Agent Control". Smoke test: `./mcp-test.sh` (add `BROWSER_AGENT_CONTROL=1` to the app's environment, or switch it on in the menu, to exercise the page tools).

## Terminal pane (cmd+J)

A shell in a pane at the bottom of the page card. Cmd+J toggles it (the shell stays alive while hidden; drag the top edge to resize, height is remembered). The Quick Panel moved to shift+cmd+J. Also in the cmd+K palette as "Terminal".

How it works: `engine/term.ts` (Bun, native pty via `Bun.spawn` `terminal`) runs your login shell. The app talks to it over the child's stdin/stdout (base64 NDJSON) and relays to xterm.js in a private WKWebView loaded from `engine/vendor/term.html`. Needs Bun with pty support (1.3+). Closing the app (or a crash/kill -9) closes the pipe, and `term.ts` then kills the shell's process group.

Security notes:
- No listening port, no WebSocket, no token. We chose the pipe design over a localhost socket on purpose: a socket is reachable from any web page (CORS does not apply to WebSockets, loopback can be port-scanned, DNS rebinding), a pipe is not.
- The terminal web view has its own configuration: non-persistent data store, no tracker rules, a single script handler (`term`) that only accepts messages from the main frame of the local page. Tab web views never see it.
- It cancels every navigation except its own local page; links printed by the shell open in a normal tab (http/https only). Output goes through `term.write`, never innerHTML; the page has a strict CSP.
- Child env drops `TERM_TOKEN`, `BENCH`, `BROWSER_DEMO`. `term.ts` never logs keystrokes or output. The shell runs as you with your normal permissions: that is the point of a terminal.
- Tests: `bun test engine/term.test.ts` (shell runs, env scrubbed, exits on stdin EOF).

Vendored third-party code: xterm.js and its fit addon in `engine/vendor/xterm/` (MIT, license and SHA256SUMS next to them; pinned at @xterm/xterm 6.0.0 and @xterm/addon-fit 0.11.0, checked in and verified by SHA256SUMS, never loaded from a CDN). One local patch: in `xterm.js` the escape-sequence `PAYLOAD_LIMIT` is `2e5` instead of the upstream `1e7`, which caps the size of a single control-string payload the terminal pane will buffer; `xterm.css` and `addon-fit.js` are byte-identical to upstream. `xterm.css` also carries code derived from VS Code (MIT, Copyright (c) Microsoft Corporation). Re-vendor manually to update, and re-apply the patch.

## Parallel engine (Bun preview + WebKit)

Every http(s) navigation starts WebKit on the real URL (hidden) and, at the same time, asks the local Bun reader (127.0.0.1:7777, no cookies) for a light preview. The preview shows first, then WebKit crossfades in. stats.jsonl rows have `bun_ms`, `webkit_ms`, `ms` (= WebKit), `shown`. The page URL is fetched twice. Ask URLs, localhost and `.local` hosts, and URLs with a `token`, `code`, `key` or `reset` parameter or path are never sent to the reader. Hosts in the `readerSkipHosts` user default are skipped too; that default is empty unless set, and the app has no built-in list. The menu item is "Toggle Auto (Bun reader) / WebKit only" (Cmd+E). It switches parallel / WebKit only from the next navigation; stats.jsonl and the toast call the parallel mode "parallel". BENCH=1 keeps the single-engine loader.

## Debug hook

`open --env BROWSER_DEMO=<state> mac/build/browser.app` opens a UI state at launch for screenshots: `palette`, `plus`, `tip`, `toast`, `terminal`, `layouts`, `sidechat`, `tools`, `pins`, `ports`, `connections`, `resources`, `updates`, `awake`, `device`, `simulator`, `language`, `welcome`. `BROWSER_LANG=<code>` forces an interface language; `BROWSER_FORCE_MOTION=1` ignores the macOS Reduce Motion setting so the greeting cycle can be screenshotted (with Reduce Motion on, the greeting is static by design). Popovers close when the app loses focus, so capture them within a few seconds of launch. Demo launches never write the saved layout or session. The terminal swaps the shell prompt for a plain one (zsh only; set `FLISK_TERM_FANCY_PROMPT=1` or `FLISK_TERM_RAW=1` to keep yours) because powerline glyphs need a patched font that is not shipped.

## Docs

- [PLAYBOOK.md](PLAYBOOK.md) what fx teaches us about starting
- [AGENTS.md](AGENTS.md) rules for agents
- [ARCHITECTURE.md](ARCHITECTURE.md)
- [ICE.md](ICE.md) prioritised features
- [ROADMAP.md](ROADMAP.md)
- [UI.md](UI.md) UI direction
- [BENCH.md](BENCH.md) load-time benchmark
- [RESEARCH.md](RESEARCH.md) sources and what was not verified
- [CONTRIBUTING.md](CONTRIBUTING.md) how to change the code
- [SECURITY.md](SECURITY.md) how to report a vulnerability, and the security model

## Dev

    bun test

Contributor rules and the bug-fix-with-failing-test rule are in [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

MIT, see [LICENSE](LICENSE). Vendored xterm.js keeps its own MIT licence in `engine/vendor/xterm/LICENSE`.
