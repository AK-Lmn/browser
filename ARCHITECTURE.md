# Architecture

This describes the planned native engine. The native engine is not built. The macOS app (`mac/`), the Bun reader and the MCP server (`engine/`) are built (see README Status). vercel-labs/fx is the methodology model (layout, docs, tests, size budget, scope discipline), not code; see PLAYBOOK.md. Engine sizes and speeds are estimates from memory or the projects' own claims, not measurements.

## Layers (multi-process, so a crash or exploit stays contained)

1. **Shell / UI process (Rust).** Tabs, URL bar, history, bookmarks, settings, permissions. Terminal UI first, then egui or a tiny windowing layer. Also the CLI (`browser fetch URL --dump html|md|pdf|png`), a CDP/WebDriver-BiDi server and an MCP server.
2. **Network process.** HTTP/1.1 and HTTP/2 (hyper or libcurl-style), TLS 1.3 (rustls) with the OS cert store, cookie jar, CORS, cache, proxy, request blocking (Brave-style filter lists), robots.txt in agent mode, optional DoH. Renderers never open sockets.
3. **Renderer process (one per site, sandboxed).** seccomp/Landlock on Linux, sandbox-exec/App Sandbox on macOS. Pipeline: html5ever parse, DOM, CSS parse and cascade, style, layout (block, inline, flex first; grid later; tables), display list, raster (tiny-skia, CPU), compositor in the UI process. Images via image-rs in an isolated helper. Fonts via rustybuzz plus system fallback.
4. **JS engine (in the renderer).** QuickJS-ng with hand-written DOM bindings (Document, Element, events, fetch, XHR, timers, Storage, URL, minimal Canvas 2D) and our own event loop. Partial Web API coverage; heavy SPAs will often fail, hence the webview fallback.
5. **WebAssembly.** wasmi (or wasm3) exposed as `WebAssembly`, inside the renderer sandbox. Interpreted, so slow.
6. **Print to PDF.** Paged-media layout pass (@page, page-break-*, print stylesheet, headers/footers) then a small own PDF writer (subset fonts, vector paths, images, links, outline). Headless `--dump pdf` is the first deliverable.
7. **Wasm Linux sandbox (optional, stretch).** A small pod API (write/run/read/stop) as the interface, with unkernel (Linux 7.x compiled to Wasm) for untrusted extension/userscript code, a devtools shell and agent tools. Native embedding via unkernel-rs (Wasmtime) in an out-of-process worker. Host channels only 9p, vsock/shared memory and a Wisp-style socket proxy through our network process. Never used to render pages. Caveats: GPL-2.0 (ship as a separate add-on), needs JSPI (Safari/Firefox support unchecked), performance and security numbers are the project's own claims, escape resistance unaudited.
8. **Storage and profile.** SQLite for history, bookmarks, cookies. Per-site partitioning, private window, no telemetry by default. Sync much later.

## Engine choice

- Chosen: QuickJS-ng. Rejected: V8 (size, build, unstable API), full JavaScriptCore (large, WebKit-coupled; its LLInt-only build is a possible fallback, flag unverified), Hermes and Duktape.
- Boa (Rust) only if the whole core must be Rust.
- Rendering: html5ever + lightningcss/cssparser + small own layout. Full-compat mode via system webview, as tsubame does. Embedding Servo or Ladybird is the heavy middle option; their sizes were not evaluated.
- Language: Rust is the plan for the native core (memory safety on hostile input). The shipped app is Swift (`mac/`) plus TypeScript on Bun (`engine/`). Zig is a valid alternative following fx, but its HTML/CSS/TLS ecosystem is thinner (not verified).

## Budgets

Following fx: fail CI if cold start to first paint or stripped binary size exceeds a fixed budget. Numbers are set after the first prototype.

## Passkeys (mac app)
- WKWebView does WebAuthn for any site only when the app is signed with the restricted entitlement `com.apple.developer.web-browser.public-key-credential` (macOS 13.3+; not `com.apple.developer.web-browser`, which is iOS only). Apple grants it on request through its browser passkeys form, reportedly to the Account Holder of an organization account. Verify the terms on developer.apple.com.
- The entitlement only launches with an embedded provisioning profile that carries it. `mac/build.sh` therefore signs it in only when `SIGN_ID`, `PROFILE` and `TEAM_ID` are all set (template: `mac/browser.entitlements`). Default is ad hoc with no entitlements, which is what a local build and CI get.
- Without it, `navigator.credentials.create/get` fail for sites outside the app's own associated domains, while `PublicKeyCredential` still exists, so sites show "partial passkey support". Nothing in `WKWebViewConfiguration` changes that.
- Fallback (`Passkeys.swift`): a user script wraps the two calls; when one fails in a way that means "unsupported" the app shows a toast once per host with "Sign in with system browser", which opens the page in another browser (Safari if this app is the default).
- Info.plist declares http and https, as Apple's review asks of a browser; links opened from other apps become tabs.

## Profiles (mac app)
- Each profile has its own `WKWebsiteDataStore(forIdentifier:)`, name, icon, colour and session file. Default keeps the original store and `session.json`; others live in `~/Library/Application Support/browser/profiles/<uuid>/`, listed in `profiles.json`.
- Switch from the sidebar header button, Tools, the palette or Option+Cmd+P. A switch saves the open profile, closes its tabs and restores the other one's session under its own store.
- "Sign in with Flisk" opens login.flisk.si/start in a private window, catches the redirect to account.flisk.si/auth, verifies the Ed25519 token against login.flisk.si/key (audience account.flisk.si, not expired) and creates a profile named after the GitHub login with its public avatar. No token, cookie or secret is stored; the token lives 60 seconds in memory.
- Limits: the Flisk sign-in service accepts only https return URLs, so a system browser or ASWebAuthenticationSession with a `flisk-browser://` callback needs a service change first (and `.https` callbacks need associated domains). Flisk SSO is GitHub underneath and has no passkey sign-in yet. The chat pane and the Bun preview still use the default store.
