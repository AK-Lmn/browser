// "Bun engine": fetch + strip + restyle. No JS, no CSS from the page. Runs on JavaScriptCore via Bun.
// Not a real browser engine (no layout/paint); a reader-style renderer to compare against WebKit.
const port = Number(process.env.PORT ?? 7777)
const KEEP = new Set(["href", "src", "alt"])
const STYLE = `<style>body{font:16px/1.6 system-ui;max-width:760px;margin:2rem auto;padding:0 1rem;color:#1f2328}
a{color:#1a4fd6}img{max-width:100%}pre,code{background:#f4f4f5;overflow:auto}</style>`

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
    const page = (msg: string, status: number) => new Response(`<!doctype html><meta charset=utf-8>${STYLE}<h1>Cannot open page</h1><p>${msg.replace(/</g, "&lt;")}</p><p><a href="${base.href}">${base.href.replace(/</g, "&lt;")}</a></p>`, { status, headers: { "content-type": "text/html; charset=utf-8" } })
    let up: Response
    try { up = await fetch(base, { headers: { "user-agent": "browser-bun-engine/0.1", accept: "text/html" }, redirect: "follow", signal: AbortSignal.timeout(15000) }) }
    catch (e) { console.error("fetch failed:", base.href, String(e)); return page("Could not reach this site: " + String(e).replace(/^.*?: /, ""), 502) }
    if (!(up.headers.get("content-type") ?? "").includes("html")) return page("Not an HTML page (" + (up.headers.get("content-type") ?? "unknown type") + "). Use WebKit mode (⌘E).", 415)
    const finalUrl = new URL(up.url)
    const abs = (v: string) => { try { return new URL(v, finalUrl).href } catch { return "" } }
    const rw = new HTMLRewriter()
      .on("script,style,svg,noscript,iframe,link,meta,object,embed,form,input,button,video,audio", { element: e => e.remove() })
      .on("*", { element: e => { for (const [n] of [...e.attributes]) if (!KEEP.has(n)) e.removeAttribute(n) } })
      .on("a", { element: e => { const h = e.getAttribute("href"); if (h) e.setAttribute("href", "/?url=" + encodeURIComponent(abs(h))) } })
      .on("img", { element: e => { const s = e.getAttribute("src"); if (s) e.setAttribute("src", abs(s)) } })
      .on("head", { element: e => e.append(STYLE, { html: true }) })
    const out = rw.transform(new Response(up.body, { headers: { "content-type": "text/html; charset=utf-8" } }))
    const body = await out.text()
    const ms = (performance.now() - t0).toFixed(0)
    return new Response(body, { headers: { "content-type": "text/html; charset=utf-8", "x-engine-ms": ms } })
  },
})
console.log("bun engine on http://127.0.0.1:" + port)
