// MCP tools that drive the REAL page in the running Mac app (WKWebView, so JS-rendered pages work), through the app's
// Agent Control socket (mac/AgentControl.swift). The page side is window.__fb (mac/AgentControlJS.swift).
// The socket exists only while the user has turned on Tools > Agent Control in the app.
import { existsSync } from "fs"
import { homedir } from "os"

export const OFF = "Agent Control is off: open the browser app, Tools > Agent Control"
const sockPath = () => process.env.BROWSER_CONTROL_SOCK || homedir() + "/Library/Application Support/browser/control.sock"
const MAX_OUT = 14000

/** One request over the socket (newline JSON each way). Throws OFF when there is nothing to connect to. */
export async function rpc(req: Record<string, unknown>, timeoutMs = 80000): Promise<any> {
  const path = sockPath()
  if (!existsSync(path)) throw new Error(OFF)
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = []
    let settled = false
    const end = (f: () => void) => { if (!settled) { settled = true; clearTimeout(timer); f() } }
    const timer = setTimeout(() => end(() => reject(new Error("Agent Control did not answer in time"))), timeoutMs)
    Bun.connect({
      unix: path,
      socket: {
        open(s) { s.write(JSON.stringify(req) + "\n") },
        data(s, d) {
          chunks.push(Buffer.from(d))
          const all = Buffer.concat(chunks), i = all.indexOf(10)
          if (i < 0) return
          end(() => { try { resolve(JSON.parse(all.subarray(0, i).toString("utf8"))) } catch { reject(new Error("bad reply from Agent Control")) } })
          s.end()
        },
        close() { end(() => reject(new Error("Agent Control closed the connection"))) },
        error(_s, e) { end(() => reject(new Error(String(e)))) },
        connectError() { end(() => reject(new Error(OFF))) },
      },
    }).catch(() => end(() => reject(new Error(OFF))))
  })
}

const need = (r: any) => { if (!r || r.ok === false) throw new Error(String(r?.error ?? "Agent Control error")); return r }

/** Runs `body` (JS statements, may `return` a value and `await`) in the page with A = args, and returns the JSON value. */
async function page(a: any, body: string, args: unknown = {}): Promise<any> {
  const js = `const A=${JSON.stringify(args)};const __r=await (async()=>{${body}})();return JSON.stringify(__r===undefined?null:__r)`
  const r = need(await rpc({ op: "eval", tab: a.tab, js }))
  return typeof r.result === "string" ? JSON.parse(r.result) : r.result
}

const clip = (s: string) => (s.length > MAX_OUT ? s.slice(0, MAX_OUT) + `\n[truncated at ${MAX_OUT} chars]` : s)
const j = (o: unknown) => clip(JSON.stringify(o))

/** A tool's `url` argument: with a tab it navigates that tab, without one it opens a new tab. Returns the tab id to use. */
async function openFirst(a: any): Promise<void> {
  if (!a.url) return
  if (!/^https?:\/\//.test(String(a.url))) throw new Error("url must start with http(s)://")
  if (a.tab) need(await rpc({ op: "navigate", tab: a.tab, url: a.url }))
  else { const r = need(await rpc({ op: "open", url: a.url })); a.tab = r.tab }
  await page(a, "await __fb.settle(2500);return 1").catch(() => {})
}

export function selectorOrRole(a: any) {
  if (!a.selector && !(a.role && a.name) && !a.text) throw new Error("give selector, or role and name")
  return { selector: a.selector, role: a.role, name: a.name, text: a.text }
}

/** Added and removed lines between two outlines (as sets, capped). */
export function diffLines(before: string[], after: string[], cap = 12) {
  const b = new Set(before), a = new Set(after)
  const added = after.filter(l => !b.has(l)), removed = before.filter(l => !a.has(l))
  return { added: added.slice(0, cap), removed: removed.slice(0, cap), more: Math.max(0, added.length - cap) + Math.max(0, removed.length - cap) }
}

const tabProp = { tab: { type: "string", description: "Tab id from list_tabs; default is the current tab" } }
const selProps = {
  selector: { type: "string", description: "CSS selector" },
  role: { type: "string", description: "ARIA role (button, link, textbox, heading, ...); use with name" },
  name: { type: "string", description: "Accessible name (substring, case-insensitive); use with role" },
}

export const controlTools = [
  { name: "list_tabs", description: "List the tabs of the browser app's main window with the ids the other page tools take as `tab`. Needs Tools > Agent Control turned on in the app.",
    inputSchema: { type: "object", properties: {} } },
  { name: "get_dom_outline", description: "Compact outline of the real page (landmarks, headings, forms, links, buttons, inputs) with stable CSS selectors and visible text. Cheaper than a screenshot. If `url` is given it opens a new tab (or navigates `tab`) first.",
    inputSchema: { type: "object", properties: { url: { type: "string" }, max_depth: { type: "number", description: "Landmark nesting to descend, default 8" }, ...tabProp } } },
  { name: "query_selector", description: "Find elements by CSS selector or by role+name and return text, attributes, bounding box (viewport pixels), visibility and enabled state.",
    inputSchema: { type: "object", properties: { ...selProps, limit: { type: "number", description: "max matches, default 10, max 25" }, ...tabProp } } },
  { name: "click", description: "Click an element (CSS selector or role+name). Returns whether it worked, the new URL and a short diff of what changed on the page.",
    inputSchema: { type: "object", properties: { ...selProps, ...tabProp } } },
  { name: "fill_form", description: "Fill form fields. `fields` maps a CSS selector to a value (text; true/false for checkboxes; option value or label for selects). Set `submit` to true (submits the form of the last field) or to the selector of a submit button. Returns a result per field, validation messages and the resulting URL.",
    inputSchema: { type: "object", properties: { fields: { type: "object", additionalProperties: { type: ["string", "number", "boolean"] } }, submit: { type: ["boolean", "string"] }, ...tabProp }, required: ["fields"] } },
  { name: "wait_for", description: "Wait until a selector is visible, some text appears, or the network is idle (give exactly one). Returns {met, elapsed_ms}.",
    inputSchema: { type: "object", properties: { selector: { type: "string" }, text: { type: "string" }, network_idle: { type: "boolean" }, timeout_ms: { type: "number", description: "default 5000, max 30000" }, ...tabProp } } },
  { name: "get_console_and_network", description: "JSON lines of what the page recorded since Agent Control was on or the page loaded: JS errors, console.error/warn, unhandled rejections, failed (status 0 or >=400) and slow (>=1s) requests. The first line has `now`: pass it as `since` next time.",
    inputSchema: { type: "object", properties: { since: { type: "number", description: "epoch ms; only newer entries" }, filter: { type: "string", description: "errors | console | network | failed | slow | warnings, or any text to match" }, ...tabProp } } },
  { name: "assert_text_or_state", description: "Check page state. Each check is one of {selector, text_contains | text_equals | exists | visible | enabled | checked | value | count | attr}, {url_matches} (regex), {url_contains}, {title_contains}, {page_text_contains}, {page_text_absent}. Returns pass/fail per check with the actual value.",
    inputSchema: { type: "object", properties: { checks: { type: "array", items: { type: "object" } }, ...tabProp }, required: ["checks"] } },
  { name: "accessibility_snapshot", description: "Compact accessibility tree of the real page (roles, names, states such as checked, disabled, expanded). If `url` is given it opens a new tab (or navigates `tab`) first.",
    inputSchema: { type: "object", properties: { url: { type: "string" }, ...tabProp } } },
]

const handlers: Record<string, (a: any) => Promise<string>> = {
  async list_tabs() {
    const r = need(await rpc({ op: "tabs" }))
    if (!r.tabs.length) return "No tabs."
    return clip(r.tabs.map((t: any) => `${t.current ? "*" : " "} ${t.id}  "${String(t.title).slice(0, 60)}"  ${String(t.url).slice(0, 160)}${t.loading ? "  (loading)" : ""}${t.loaded ? "" : "  (not loaded)"}`).join("\n"))
  },

  async get_dom_outline(a) {
    await openFirst(a)
    const o = await page(a, "return __fb.tree({maxDepth:A.d,cap:150})", { d: a.max_depth ?? 8 })
    return clip(`# ${o.title}\n${o.url}\ntab ${a.tab ?? "(current)"}\n` + o.lines.join("\n") + (o.truncated ? `\n[truncated: ${o.lines.length} of ${o.total} nodes shown; use query_selector or a smaller max_depth]` : ""))
  },

  async query_selector(a) {
    const q = selectorOrRole(a)
    const o = await page(a, "return __fb.query(A)", { ...q, limit: Math.min(Number(a.limit) || 10, 25) })
    return j({ total: o.total, shown: o.matches.length, truncated: o.total > o.matches.length, matches: o.matches })
  },

  async click(a) {
    const q = selectorOrRole(a)
    const before = await page(a, "return {url:location.href,lines:__fb.flat()}")
    let res: any
    try { res = await page(a, "return __fb.click(A)", q) }
    catch (e) { if (/invalid selector/i.test(String(e))) throw e; res = { ok: true, note: "the page navigated while clicking" } }
    if (res.ok === false) return j(res)
    await rpc({ op: "settle", tab: a.tab, timeout_ms: 10000 }).catch(() => {})
    let after: any
    try { after = await page(a, "await __fb.settle(1500);return {url:location.href,title:document.title,lines:__fb.flat()}") }
    catch { await new Promise(r => setTimeout(r, 400)); after = await page(a, "await __fb.settle(1500);return {url:location.href,title:document.title,lines:__fb.flat()}") }
    const d = diffLines(before.lines, after.lines)
    return j({ ok: true, clicked: res, url: after.url, navigated: after.url !== before.url, title: after.title, diff: d })
  },

  async fill_form(a) {
    if (!a.fields || typeof a.fields !== "object") throw new Error("fields must map selector to value")
    const fields = await page(a, "return __fb.fill(A.fields)", { fields: a.fields })
    let submitted: any = null
    if (a.submit) {
      try { submitted = await page(a, "return __fb.submit(A.s===true?null:A.s,A.fields)", { s: a.submit, fields: a.fields }) }
      catch (e) { submitted = { ok: true, note: "the page navigated while submitting" } }
      await rpc({ op: "settle", tab: a.tab, timeout_ms: 10000 }).catch(() => {})
      await page(a, "await __fb.settle(1500);return 1").catch(() => {})
    }
    const after = await page(a, "return {url:location.href,title:document.title,problems:__fb.problems(A.fields)}", { fields: a.fields })
    return j({ fields, submitted, validation: after.problems, url: after.url, title: after.title })
  },

  async wait_for(a) {
    const given = ["selector", "text", "network_idle"].filter(k => a[k])
    if (given.length !== 1) throw new Error("give exactly one of selector, text, network_idle")
    const total = Math.min(Math.max(Number(a.timeout_ms) || 5000, 100), 30000)
    const t0 = Date.now()
    const cond = { selector: a.selector, text: a.text, network_idle: !!a.network_idle }
    for (let attempt = 0; ; attempt++) {
      const left = total - (Date.now() - t0)
      try {
        const r = await page(a, "return await __fb.waitFor(A.c,A.t)", { c: cond, t: Math.max(left, 100) })
        return j({ met: r.met, elapsed_ms: Date.now() - t0 })
      } catch (e) {
        if (/invalid selector/i.test(String(e)) || attempt >= 3) throw e
        // the page navigated under the wait: let it load, then keep waiting with the time that is left
        await rpc({ op: "settle", tab: a.tab, timeout_ms: Math.max(left, 500) }).catch(() => {})
        if (Date.now() - t0 >= total) return j({ met: false, elapsed_ms: Date.now() - t0 })
      }
    }
  },

  async get_console_and_network(a) {
    const o = await page(a, "return __fb.logs(A.since,A.filter)", { since: a.since ?? 0, filter: a.filter ?? "" })
    const head = JSON.stringify({ now: o.now, total: o.total, shown: o.entries.length, truncated: o.truncated, note: o.total === 0 ? "nothing recorded" : undefined })
    return clip([head, ...o.entries.map((e: any) => JSON.stringify(e))].join("\n"))
  },

  async assert_text_or_state(a) {
    if (!Array.isArray(a.checks) || !a.checks.length) throw new Error("checks must be a non-empty array")
    if (a.checks.length > 50) throw new Error("at most 50 checks")
    const rs = await page(a, "return A.checks.map(function(c){return __fb.check(c)})", { checks: a.checks })
    const failed = rs.filter((r: any) => !r.pass).length
    return j({ pass: failed === 0, passed: rs.length - failed, failed, results: rs })
  },

  async accessibility_snapshot(a) {
    await openFirst(a)
    const o = await page(a, "return __fb.tree({ax:true,sel:false,cap:250,maxDepth:30})")
    return clip(`# ${o.title}\n${o.url}\n` + o.lines.join("\n") + (o.truncated ? `\n[truncated: ${o.lines.length} of ${o.total} nodes shown]` : ""))
  },
}

export const isControlTool = (n: string) => n in handlers
export const callControl = (n: string, a: any) => handlers[n](a ?? {})
