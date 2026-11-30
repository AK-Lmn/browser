// "Bun engine": fetch + strip + restyle. No JS, no CSS from the page. Runs on JavaScriptCore via Bun.
// Not a real browser engine (no layout/paint); a reader-style renderer. Tells the browser to fall back to WebKit when a page needs JS.
import { readPage, STYLE } from "./reader"
const port = Number(process.env.PORT ?? 7777)
const esc = (s: string) => s.replace(/</g, "&lt;")

Bun.serve({
  port,
  hostname: "127.0.0.1",
  async fetch(req) {
    const t0 = performance.now()
    const target = new URL(req.url).searchParams.get("url")
    if (!target) return new Response("missing ?url=", { status: 400 })
    let base: URL
    try { base = new URL(target) } catch { return new Response("bad url", { status: 400 }) }
    if (!/^https?:$/.test(base.protocol)) return new Response("http(s) only", { status: 400 })
    const fail = (msg: string, status: number) => new Response(`<!doctype html><meta charset=utf-8>${STYLE}<h1>Cannot open page</h1><p>${esc(msg)}</p><p><a href="${esc(base.href)}">${esc(base.href)}</a></p>`,
      { status, headers: { "content-type": "text/html; charset=utf-8", "x-engine-fallback": "error" } })
    try {
      const r = await readPage(base, { rewriteLinks: true })
      const headers: Record<string, string> = { "content-type": "text/html; charset=utf-8", "x-engine-ms": (performance.now() - t0).toFixed(0), "x-text-len": String(r.textLen), "x-scripts": String(r.scripts) }
      if (r.textLen < 800) headers["x-engine-fallback"] = "js-needed"
      return new Response(r.html, { headers })
    } catch (e) { console.error("read failed:", base.href, String(e)); return fail(String(e).replace(/^.*?: /, ""), 502) }
  },
})
console.log("bun engine on http://127.0.0.1:" + port)
