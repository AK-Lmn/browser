import { existsSync } from "fs"
import { controlSock, OFF, rpc, need, callControl } from "./control"
// Shared by engine.ts (browser) and mcp.ts: fetch a page, strip it down, count readable text.
export const KEEP = new Set(["href", "src", "alt"])
export const STYLE = `<style>body{font:16px/1.6 system-ui;max-width:760px;margin:2rem auto;padding:0 1rem;color:#1f2328}
a{color:#1a4fd6}img{max-width:100%;max-height:320px;object-fit:contain}pre,code{background:#f4f4f5;overflow:auto}</style>`

export type Read = { html: string; textLen: number; scripts: number; finalUrl: URL; status: number; rendered?: boolean }

/** The one stripping pipeline, shared by the static fetch and the rendered path. `body` is a stream or the HTML text. */
async function strip(body: ReadableStream | string | null, finalUrl: URL, opts: { rewriteLinks: boolean }): Promise<Pick<Read, "html" | "textLen" | "scripts">> {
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
  const html = await rw.transform(new Response(body, { headers: { "content-type": "text/html; charset=utf-8" } })).text()
  return { html, textLen, scripts }
}

// Decode the bytes with the page's charset: the Content-Type header first, then a <meta charset> in the first 2 KB, else UTF-8.
export function decodeHtml(buf: ArrayBuffer, contentType: string): string {
  let cs = /charset=["']?\s*([\w-]+)/i.exec(contentType)?.[1]
  if (!cs) cs = /<meta[^>]+charset=["']?\s*([\w-]+)/i.exec(new TextDecoder("latin1").decode(buf.slice(0, 2048)))?.[1]
  try { return new TextDecoder(cs ?? "utf-8").decode(buf) } catch { return new TextDecoder("utf-8").decode(buf) }   // unknown label: read as UTF-8
}

export async function readPage(base: URL, opts: { rewriteLinks: boolean }): Promise<Read> {
  const up = await fetch(base, { headers: { "user-agent": "browser-bun-engine/0.1", accept: "text/html" }, redirect: "follow", signal: AbortSignal.timeout(15000) })
  const ct = up.headers.get("content-type") ?? ""
  if (!ct.includes("html")) throw new Error("Not an HTML page (" + (ct || "unknown type") + ")")
  const finalUrl = new URL(up.url)
  const html = decodeHtml(await up.arrayBuffer(), ct)
  return { ...(await strip(html, finalUrl, opts)), finalUrl, status: up.status }
}

// JS mode. Page JavaScript never runs in this process: the page is rendered by the browser app's WKWebView through Agent
// Control (isolated, non-persistent tab) and only its serialized DOM comes back, which then goes through the same strip().
export class RenderUnavailable extends Error {
  constructor(why: string) { super(why); this.name = "RenderUnavailable" }
}
export const renderReachable = () => existsSync(controlSock())

let active = 0
const queue: (() => void)[] = []
async function slot<T>(f: () => Promise<T>): Promise<T> {
  const max = Math.max(1, Number(process.env.BROWSER_RENDER_MAX) || 4)
  if (active >= max) await new Promise<void>(r => queue.push(r))   // a finishing render hands its slot straight to the next in line
  else active++
  try { return await f() } finally { const next = queue.shift(); if (next) next(); else active-- }
}

export async function readRendered(base: URL, opts: { rewriteLinks?: boolean; timeoutMs?: number } = {}): Promise<Read> {
  if (!/^https?:$/.test(base.protocol)) throw new Error("url must start with http(s)://")
  if (!renderReachable()) throw new RenderUnavailable(OFF)   // never launch the app from here: the user has not asked for JS mode yet
  const timeoutMs = opts.timeoutMs ?? (Number(process.env.BROWSER_RENDER_TIMEOUT_MS) || 8000)
  return slot(async () => {
    let tab = ""
    try {
      let r: any
      try { r = need(await rpc({ op: "open_tab", url: base.href, isolated: true, timeout_ms: 20000 })) }
      catch (e) { if (String(e).includes(OFF)) throw new RenderUnavailable(OFF); throw e }
      tab = r.tab
      const t0 = Date.now()
      await rpc({ op: "settle", tab, timeout_ms: timeoutMs }).catch(() => {})
      await callControl("wait_for", { tab, network_idle: true, timeout_ms: Math.max(500, timeoutMs - (Date.now() - t0)) }).catch(() => {})
      const e = need(await rpc({ op: "eval", tab, js: "return JSON.stringify({html:'<!doctype html>'+document.documentElement.outerHTML,url:location.href})" }))
      const v = typeof e.result === "string" ? JSON.parse(e.result) : e.result
      const o = typeof v === "string" ? JSON.parse(v) : v
      let finalUrl = base
      try { finalUrl = new URL(o.url) } catch {}
      return { ...(await strip(String(o.html), finalUrl, { rewriteLinks: !!opts.rewriteLinks })), finalUrl, status: 200, rendered: true }
    } finally {
      if (tab) await rpc({ op: "close_tab", tab }, 5000).catch(() => {})
    }
  })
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
