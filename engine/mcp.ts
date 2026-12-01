// MCP server (stdio, newline-delimited JSON-RPC, zero dependencies) for the browser.
// Tools: fetch_page, search, open_in_browser, browser_stats, plus list_tabs, get_dom_outline, query_selector, click, fill_form,
// wait_for, get_console_and_network, assert_text_or_state, accessibility_snapshot (control.ts: drive the real page in the app).
import { readPage, toMarkdown } from "./reader"
import { controlTools, isControlTool, callControl } from "./control"
import { homedir } from "os"
import { readFileSync } from "fs"

const SEARCH = "https://search.flisk.si/?q="
const STATS = homedir() + "/Library/Application Support/browser/stats.jsonl"
const MAX = 20000

const tools: any[] = [
  { name: "fetch_page", description: "Fetch a web page with the browser's Bun reader and return it as markdown (no JavaScript is run). Warns when the page likely needs JS.",
    inputSchema: { type: "object", properties: { url: { type: "string", description: "http(s) URL" } }, required: ["url"] } },
  { name: "search", description: "Search the web and map with search.flisk.si (the browser's default search) and return the results as markdown.",
    inputSchema: { type: "object", properties: { query: { type: "string" } }, required: ["query"] } },
  { name: "open_in_browser", description: "Open a URL or search in a new tab of the user's running browser app on their Mac.",
    inputSchema: { type: "object", properties: { url: { type: "string" }, query: { type: "string", description: "Search text, used if url is empty" } } } },
  { name: "browser_stats", description: "Local load-time stats per engine (webkit / bun) from the browser's stats file. Nothing is sent anywhere.",
    inputSchema: { type: "object", properties: {} } },
]

tools.push(...controlTools)

async function fetchMd(u: string) {
  const r = await readPage(new URL(u), { rewriteLinks: false })
  let md = toMarkdown(r.html)
  if (md.length > MAX) md = md.slice(0, MAX) + "\n\n[truncated at " + MAX + " chars]"
  const warn = r.textLen < 800 ? "> Note: very little text found; this page probably needs JavaScript, so the content may be incomplete. Use open_in_browser to see it in WebKit.\n\n" : ""
  return `# ${r.finalUrl.href}\n\n${warn}${md}`
}

async function call(name: string, a: any): Promise<string | { text: string; image: { data: string; mimeType: string } }> {
  if (isControlTool(name)) return callControl(name, a)
  if (name === "fetch_page") return fetchMd(String(a.url))
  if (name === "search") return fetchMd(SEARCH + encodeURIComponent(String(a.query)))
  if (name === "open_in_browser") {
    const u = a.url ? String(a.url) : SEARCH + encodeURIComponent(String(a.query ?? ""))
    if (!/^https?:\/\//.test(u)) throw new Error("url must start with http(s)://")
    const p = Bun.spawn(["open", "flisk-browser://open?url=" + encodeURIComponent(u)])
    const code = await p.exited
    if (code !== 0) throw new Error("`open` failed (exit " + code + "). Is the browser app built? Run mac/build.sh and open it once.")
    return "Opened in the browser app: " + u
  }
  if (name === "browser_stats") {
    let text = ""
    try { text = readFileSync(STATS, "utf8") } catch { return "No stats yet." }
    const g: Record<string, { n: number; ms: number; err: number }> = {}
    for (const l of text.split("\n").filter(Boolean)) {
      try { const o = JSON.parse(l); const e = (g[o.engine] ??= { n: 0, ms: 0, err: 0 }); e.n++; e.ms += o.ms; if (o.error || o.status >= 400) e.err++ } catch {}
    }
    return Object.entries(g).map(([k, v]) => `${k}: ${v.n} loads, avg ${Math.round(v.ms / v.n)} ms, ${v.err} errors`).join("\n") || "No stats yet."
  }
  throw new Error("unknown tool " + name)
}

const send = (o: unknown) => process.stdout.write(JSON.stringify(o) + "\n")
async function handle(m: any) {
  const { id, method, params } = m
  if (id === undefined) return // notification
  try {
    if (method === "initialize") return send({ jsonrpc: "2.0", id, result: { protocolVersion: params?.protocolVersion ?? "2024-11-05", capabilities: { tools: {} }, serverInfo: { name: "browser", version: "0.1.0" } } })
    if (method === "ping") return send({ jsonrpc: "2.0", id, result: {} })
    if (method === "tools/list") return send({ jsonrpc: "2.0", id, result: { tools } })
    if (method === "tools/call") {
      try { const out = await call(params.name, params.arguments ?? {}); const content = typeof out === "string" ? [{ type: "text", text: out }] : [{ type: "text", text: out.text }, { type: "image", data: out.image.data, mimeType: out.image.mimeType }]; return send({ jsonrpc: "2.0", id, result: { content } }) }
      catch (e) { return send({ jsonrpc: "2.0", id, result: { isError: true, content: [{ type: "text", text: String(e) }] } }) }
    }
    send({ jsonrpc: "2.0", id, error: { code: -32601, message: "method not found: " + method } })
  } catch (e) { send({ jsonrpc: "2.0", id, error: { code: -32603, message: String(e) } }) }
}
let buf = ""
process.stdin.setEncoding("utf8")
process.stdin.on("data", c => { buf += c; let i; while ((i = buf.indexOf("\n")) >= 0) { const line = buf.slice(0, i).trim(); buf = buf.slice(i + 1); if (line) try { handle(JSON.parse(line)) } catch {} } })
