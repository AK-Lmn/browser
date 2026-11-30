// Shared by engine.ts (browser) and mcp.ts: fetch a page, strip it down, count readable text.
export const KEEP = new Set(["href", "src", "alt"])
export const STYLE = `<style>body{font:16px/1.6 system-ui;max-width:760px;margin:2rem auto;padding:0 1rem;color:#1f2328}
a{color:#1a4fd6}img{max-width:100%;max-height:320px;object-fit:contain}pre,code{background:#f4f4f5;overflow:auto}</style>`

export type Read = { html: string; textLen: number; scripts: number; finalUrl: URL; status: number }

export async function readPage(base: URL, opts: { rewriteLinks: boolean }): Promise<Read> {
  const up = await fetch(base, { headers: { "user-agent": "browser-bun-engine/0.1", accept: "text/html" }, redirect: "follow", signal: AbortSignal.timeout(15000) })
  const ct = up.headers.get("content-type") ?? ""
  if (!ct.includes("html")) throw new Error("Not an HTML page (" + (ct || "unknown type") + ")")
  const finalUrl = new URL(up.url)
  const abs = (v: string) => { try { return new URL(v, finalUrl).href } catch { return "" } }
  let textLen = 0, scripts = 0
  const rw = new HTMLRewriter()
    .on("script", { element: () => { scripts++ } })
    .on("p,li,h1,h2,h3,h4,td,pre,blockquote,a", { text: t => { textLen += t.text.trim().length } })
    .on("script,style,svg,noscript,iframe,link,meta,object,embed,form,input,button,video,audio" + (opts.rewriteLinks ? ",nav,header,footer,aside,dialog" : ""), { element: e => e.remove() })
    .on("*", { element: e => { for (const [n] of [...e.attributes]) if (!KEEP.has(n)) e.removeAttribute(n) } })
    .on("a", { element: e => { const h = e.getAttribute("href"); if (h) e.setAttribute("href", opts.rewriteLinks ? "/?url=" + encodeURIComponent(abs(h)) : abs(h)) } })
    .on("img", { element: e => { const s = e.getAttribute("src"); if (s) e.setAttribute("src", abs(s)) } })
    .on("head", { element: e => { if (opts.rewriteLinks) e.append(STYLE, { html: true }) } })
  const html = await rw.transform(new Response(up.body, { headers: { "content-type": "text/html; charset=utf-8" } })).text()
  return { html, textLen, scripts, finalUrl, status: up.status }
}

// Crude HTML -> markdown for agents. Good enough for articles and result lists.
export function toMarkdown(html: string): string {
  let s = html.replace(/<head[\s\S]*?<\/head>/gi, "")
  s = s.replace(/<h([1-6])[^>]*>([\s\S]*?)<\/h\1>/gi, (_, n, t) => "\n\n" + "#".repeat(+n) + " " + t.replace(/<[^>]+>/g, "").trim() + "\n\n")
  s = s.replace(/<a [^>]*href="([^"]*)"[^>]*>([\s\S]*?)<\/a>/gi, (_, h, t) => { const x = t.replace(/<[^>]+>/g, "").trim(); return x ? `[${x}](${h})` : "" })
  s = s.replace(/<li[^>]*>/gi, "\n- ").replace(/<(p|div|section|article|tr|br|ul|ol|table|blockquote|pre)[^>]*>/gi, "\n").replace(/<\/(p|div|section|article|tr|ul|ol|table|blockquote|pre)>/gi, "\n")
  s = s.replace(/<[^>]+>/g, "").replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'")
  return s.replace(/[ \t]+\n/g, "\n").replace(/\n{3,}/g, "\n\n").trim()
}
