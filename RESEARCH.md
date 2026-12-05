# Research

Sources and caveats. Nothing was cloned, built or benchmarked. Sizes and speed ratios are from memory unless stated.

## vercel-labs/fx
https://github.com/vercel-labs/fx (also /sdk, /examples/browser-agent, /benchmarks, https://fx.sh/docs)
Not a browser, and none of its code is used: it is our methodology model (layout, docs, tests, size budget, scope discipline), see PLAYBOOK.md. An experimental Apache-2.0 terminal coding agent in Zig (single native binary, MCP, ACP, libfx with Wasm build). Reusable: single-binary packaging, CI startup/size budgets (README claims a 2 ms limit on `fx help`, unverified), MCP/ACP, optional embedded agent panel. Not reusable as code: any rendering, JS, networking or PDF code. Only README, libfx README head, third-party notices and directory listings were read.

## fleet, linux2wasm, unkernel
- Flisk fleet (internal, not published): a Cloudflare Worker API starting agent sandbox pods; not a browser.
- Flisk linux2wasm experiment (internal, not published): the checked-out build was v86 only (about 12.6 MB, about 3 s boot, no network); an unkernel engine existed on its main branch and was not evaluated here.
- https://github.com/pithings/unkernel, https://unkernel.dev: Linux 7.x as one wasm module, GPL-2.0, needs JSPI; claims under 1 s boot, about 10 MB (project's own claims, unaudited). Derivatives: https://github.com/NJannasch/unkernel-rs, https://github.com/taeold/undocker, https://github.com/gregbell/unlab. v86: https://github.com/copy/v86.
- Unverified: Safari/Firefox JSPI support, exact linux2wasm v0.2.0 state.

## JavaScript engines
- JavaScriptCore tiers (LLInt, Baseline, DFG, FTL) verified from https://webkit.org/blog/10308/speculation-in-javascriptcore/. Interpreter-only build flag unverified. https://github.com/WebKit/WebKit
- QuickJS-ng https://github.com/quickjs-ng/quickjs, https://bellard.org/quickjs/; Boa https://github.com/boa-dev/boa; Hermes https://github.com/facebook/hermes; Duktape https://duktape.org; V8 https://v8.dev; SpiderMonkey https://spidermonkey.dev. Table of size/speed is from memory.

## Other browsers
- Ladybird https://github.com/LadybirdBrowser/ladybird (multi-process, LibWeb/LibJS/LibWasm)
- Servo https://github.com/servo/servo (embeddable Rust engine)
- Lightpanda https://github.com/lightpanda-io/browser (Zig, V8, CDP/BiDi, fetch dumps html/md/png/pdf; its "16x lighter, 9x faster" is a self-reported claim)
- tsubame https://github.com/midasdf/tsubame (Zig, WebKitGTK shell)
- Flow https://www.mintlify.com/MultiboxLabs/flow-browser (Electron, unverified)
- NetSurf https://www.netsurf-browser.org/about/ (page timed out; facts from memory)
- Linux-on-Wasm ports: https://github.com/tombl/linux, https://lwn.net/Articles/1044787/

## Not verified
Binary sizes of Servo/Ladybird, Zig ecosystem for HTML/CSS/TLS, V8/JSC internals, all ICE inputs (rough guesses).
