import { test, expect } from "bun:test"
import { readFileSync } from "fs"
import { join } from "path"

// Hard-coded test counts in prose go stale on every new test. Docs must say `bun test` instead.
const root = join(import.meta.dir, "..")
const docs = ["README.md", "ROADMAP.md", "ARCHITECTURE.md", "CONTRIBUTING.md", "AGENTS.md", "SECURITY.md"]
const countPattern = /\b\d+\s+(?:engine\s+|unit\s+|Bun\s+|smoke\s+)?tests?\b/gi

test("docs state no hard-coded test counts (use the `bun test` command)", () => {
  const hits: string[] = []
  for (const f of docs) {
    const text = readFileSync(join(root, f), "utf8")
    for (const m of text.matchAll(countPattern)) {
      const line = text.slice(0, m.index).split("\n").length
      hits.push(`${f}:${line}: ${m[0]}`)
    }
  }
  expect(hits).toEqual([])
})
