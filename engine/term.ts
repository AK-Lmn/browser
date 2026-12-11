// Terminal backend. No listening port: Swift talks to us over stdin/stdout (NDJSON, base64 payloads).
//   in  (stdin):  {"t":"in","d":"<b64 keystrokes>"}  {"t":"resize","cols":N,"rows":N}
//   out (stdout): {"t":"ready"} {"t":"out","d":"<b64 bytes>"} {"t":"exit","code":N}
// Exits when stdin closes (app quit/crash) or the parent changes, killing the shell's process group.
import { homedir } from "node:os";

const clamp = (n: unknown, lo: number, hi: number, d: number) => {
  const v = Math.floor(Number(n)); return Number.isFinite(v) ? Math.min(hi, Math.max(lo, v)) : d;
};
const send = (o: object) => { try { process.stdout.write(JSON.stringify(o) + "\n"); } catch { quit(); } };
const env: Record<string, string> = {};
for (const [k, v] of Object.entries(process.env)) if (v !== undefined && !/^(TERM_TOKEN|BENCH|BROWSER_DEMO)$/.test(k)) env[k] = v;
env.TERM = "xterm-256color"; env.COLORTERM = "truecolor";
// zsh only: a ZDOTDIR shim loads the user's own rc files, then swaps in a plain prompt (no patched-font glyphs).
if (/zsh$/.test(process.env.SHELL || "/bin/zsh") && !process.env.FLISK_TERM_RAW) {
  env.FLISK_ZDOTDIR_ORIG = process.env.ZDOTDIR || homedir(); env.ZDOTDIR = import.meta.dir + "/vendor/zdot";
}

let cols = 100, rows = 24, proc: any = null, dead = false;
const ppid0 = process.ppid;

function killShell() {
  if (!proc || dead) return; dead = true;
  const pid = proc.pid as number;
  try { process.kill(-pid, "SIGHUP"); } catch { try { proc.kill("SIGHUP"); } catch {} }
  setTimeout(() => { try { process.kill(-pid, "SIGKILL"); } catch { try { proc.kill("SIGKILL"); } catch {} } }, 1000).unref?.();
}
function quit() {
  const active = Boolean(proc && !dead);
  killShell();
  setTimeout(() => process.exit(0), active ? 1100 : 50);
}

function spawn() {
  dead = false;
  const shell = process.env.SHELL || "/bin/zsh";
  proc = (Bun as any).spawn([shell, "-l"], {
    cwd: homedir(), env,
    terminal: { cols, rows, data(_t: unknown, bytes: Uint8Array) { send({ t: "out", d: Buffer.from(bytes).toString("base64") }); } },
  });
  if (!proc.terminal) { send({ t: "out", d: Buffer.from("\r\n[terminal needs Bun >= 1.3 with pty support]\r\n").toString("base64") }); }
  const mine = proc;
  proc.exited.then((code: number) => { if (mine === proc) { dead = true; send({ t: "exit", code }); } });
}

function handle(line: string) {
  let m: any; try { m = JSON.parse(line); } catch { return; }
  if (!m || typeof m !== "object") return;   // "null", numbers, strings: ignore (null.t used to crash the process)
  if (m.t === "in" && typeof m.d === "string" && m.d.length < 262144) {
    if (dead) { spawn(); return; }           // any key after exit restarts the shell
    proc?.terminal?.write(Buffer.from(m.d, "base64"));
  } else if (m.t === "resize") {
    cols = clamp(m.cols, 10, 500, cols); rows = clamp(m.rows, 3, 200, rows);
    try { proc?.terminal?.resize(cols, rows); } catch {}
  }
}

let buf = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", (s: string) => {
  buf += s;
  if (buf.length > 1 << 20) buf = "";
  let i: number; while ((i = buf.indexOf("\n")) >= 0) { const l = buf.slice(0, i); buf = buf.slice(i + 1); if (l) handle(l); }
});
process.stdout.on("error", () => quit());
process.stdin.on("end", quit); process.stdin.on("close", quit);
process.on("SIGTERM", quit); process.on("SIGINT", quit);
setInterval(() => { if (process.ppid !== ppid0) quit(); }, 2000);

spawn(); send({ t: "ready" });
