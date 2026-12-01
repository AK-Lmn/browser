import { test, expect, beforeAll, afterAll } from "bun:test"
import { mkdtempSync, rmSync } from "fs"
import { tmpdir } from "os"
// The page tools talk to the app over a Unix socket. Here a fake app listens on one and answers canned page results.
const dir = mkdtempSync(tmpdir() + "/ctl-")
const sock = dir + "/control.sock"
process.env.BROWSER_CONTROL_SOCK = sock
const { controlTools, callControl, diffLines, OFF } = await import("./control")

const seen: any[] = []
let outline = { url: "https://x.test/", title: "X", lines: ["main", "  button \"Go\" [#go]"], total: 2, truncated: false }
let server: any
beforeAll(() => {
  server = Bun.listen({
    unix: sock,
    socket: {
      data(s, d) {
        for (const line of Buffer.from(d).toString().split("\n").filter(Boolean)) {
          const q = JSON.parse(line); seen.push(q)
          let r: any = { ok: true }
          if (q.op === "tabs") r = { ok: true, tabs: [{ id: "ab12cd34", index: 0, current: true, url: "https://x.test/", title: "X", loading: false, loaded: true }] }
          if (q.op === "open") r = { ok: true, tab: "ffff0000", url: q.url, title: "T", loading: false }
          if (q.op === "eval") {
            const js: string = q.js
            let v: any = null
            if (js.includes("__fb.tree(")) v = outline
            else if (js.includes("__fb.query(")) v = { total: 1, matches: [{ selector: "#go", role: "button", name: "Go", visible: true }] }
            else if (js.includes("__fb.flat()")) v = { url: "https://x.test/" + (seen.filter(x => x.op === "eval" && x.js.includes("__fb.click(")).length ? "next" : ""), title: "X", lines: seen.filter(x => x.op === "eval" && x.js.includes("__fb.click(")).length ? ["main", "p \"Done\""] : ["main", "p \"Todo\""] }
            else if (js.includes("__fb.click(")) v = { ok: true, selector: "#go", role: "button", name: "Go", matches: 1 }
            else if (js.includes("__fb.fill(")) v = [{ selector: "#a", ok: true, value: "x" }]
            else if (js.includes("__fb.problems(")) v = { url: "https://x.test/", title: "X", problems: [{ selector: "#a", message: "Required" }] }
            else if (js.includes("__fb.waitFor(")) v = { met: true, elapsed_ms: 12 }
            else if (js.includes("__fb.logs(")) v = { now: 99, total: 1, truncated: false, entries: [{ t: 98, type: "console.error", msg: "boom" }] }
            else if (js.includes("__fb.check(")) v = [{ check: { url_matches: "x" }, pass: true, actual: "https://x.test/" }, { check: { selector: "#q" }, pass: false, actual: "no element matches" }]
            r = { ok: true, result: JSON.stringify(v) }
          }
          s.write(JSON.stringify({ ...r, id: q.id }) + "\n")
        }
      },
    },
  })
})
afterAll(() => { server.stop(true); rmSync(dir, { recursive: true, force: true }) })

test("nine page tools are declared, all optionally take tab", () => {
  expect(controlTools.map(t => t.name)).toEqual(["list_tabs", "get_dom_outline", "query_selector", "click", "fill_form", "wait_for", "get_console_and_network", "assert_text_or_state", "accessibility_snapshot"])
  for (const t of controlTools.filter(t => t.name !== "list_tabs")) expect((t.inputSchema.properties as any).tab).toBeDefined()
})

test("list_tabs shows ids", async () => {
  const out = await callControl("list_tabs", {})
  expect(out).toContain("ab12cd34"); expect(out.startsWith("*")).toBe(true)
})

test("get_dom_outline with url opens a new tab, then reads the outline of that tab", async () => {
  seen.length = 0
  const out = await callControl("get_dom_outline", { url: "https://x.test/" })
  expect(seen[0].op).toBe("open")
  expect(seen.filter(x => x.op === "eval").every(x => x.tab === "ffff0000")).toBe(true)
  expect(out).toContain("button \"Go\"")
})

test("get_dom_outline with a tab navigates that tab and reports truncation", async () => {
  seen.length = 0
  outline = { ...outline, truncated: true, total: 400 }
  const out = await callControl("get_dom_outline", { url: "https://x.test/a", tab: "ab12cd34" })
  expect(seen[0]).toMatchObject({ op: "navigate", tab: "ab12cd34" })
  expect(out).toContain("[truncated: 2 of 400 nodes shown")
})

test("query_selector needs a selector or role+name", async () => {
  await expect(callControl("query_selector", {})).rejects.toThrow("selector")
  const o = JSON.parse(await callControl("query_selector", { role: "button", name: "Go" }))
  expect(o.matches[0].selector).toBe("#go"); expect(o.truncated).toBe(false)
})

test("click returns url and a diff of what changed", async () => {
  seen.length = 0
  const o = JSON.parse(await callControl("click", { selector: "#go" }))
  expect(o.ok).toBe(true); expect(o.navigated).toBe(true); expect(o.url).toBe("https://x.test/next")
  expect(o.diff.added).toEqual(['p "Done"']); expect(o.diff.removed).toEqual(['p "Todo"'])
  expect(seen.some(x => x.op === "settle")).toBe(true)
})

test("fill_form returns per-field results and validation", async () => {
  const o = JSON.parse(await callControl("fill_form", { fields: { "#a": "x" }, submit: true }))
  expect(o.fields[0].ok).toBe(true); expect(o.validation[0].message).toBe("Required"); expect(o.url).toBe("https://x.test/")
})

test("wait_for wants exactly one condition", async () => {
  await expect(callControl("wait_for", { selector: "#a", text: "b" })).rejects.toThrow("exactly one")
  expect(JSON.parse(await callControl("wait_for", { text: "hi", timeout_ms: 500 }))).toMatchObject({ met: true })
})

test("get_console_and_network is JSON lines with a header", async () => {
  const lines = (await callControl("get_console_and_network", { since: 5 })).split("\n").map(l => JSON.parse(l))
  expect(lines[0].now).toBe(99); expect(lines[1].msg).toBe("boom")
})

test("assert_text_or_state reports pass and fail per check", async () => {
  const o = JSON.parse(await callControl("assert_text_or_state", { checks: [{ url_matches: "x" }, { selector: "#q" }] }))
  expect(o).toMatchObject({ pass: false, passed: 1, failed: 1 })
  await expect(callControl("assert_text_or_state", { checks: [] })).rejects.toThrow()
})

test("accessibility_snapshot returns the tree", async () => {
  expect(await callControl("accessibility_snapshot", {})).toContain("main")
})

test("diffLines caps and counts the rest", () => {
  const d = diffLines([], Array.from({ length: 20 }, (_, i) => "l" + i), 5)
  expect(d.added.length).toBe(5); expect(d.more).toBe(15)
})

test("without the socket the tools say how to turn Agent Control on", async () => {
  server.stop(true)
  await expect(callControl("list_tabs", {})).rejects.toThrow(OFF)
  expect(OFF).toBe("Agent Control is off: open the browser app, Tools > Agent Control")
})

test("mcp.ts over stdio: tools/list has 13 tools and a page tool without the app answers isError", async () => {
  const p = Bun.spawn([process.execPath, import.meta.dir + "/mcp.ts"], { stdin: "pipe", stdout: "pipe", stderr: "ignore", env: { ...process.env, BROWSER_CONTROL_SOCK: dir + "/none.sock" } })
  p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }) + "\n")
  p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "list_tabs", arguments: {} } }) + "\n")
  p.stdin.flush()
  const rd = p.stdout.getReader(); let buf = ""
  while ((buf.match(/\n/g) ?? []).length < 2) { const { value, done } = await rd.read(); if (done) break; buf += new TextDecoder().decode(value) }
  p.kill()
  const [a, b] = buf.trim().split("\n").map(l => JSON.parse(l))
  expect(a.result.tools.length).toBe(13)
  expect(b.result.isError).toBe(true); expect(b.result.content[0].text).toContain(OFF)
})
