// A learner's hands on the PYITE web UI, for the local-model GUI tester (scripts/llm-tester).
// Holds one real browser page on http://localhost:8080 and exposes only learner actions over a
// loopback HTTP port; gui.mjs is the command-line client the model calls. Every action clicks or
// types in the real UI. "Apply solution" and "Start solved" are deliberately not offered.
//   node gui-server.mjs [--headless]      (headed by default, so a person can watch)
//   GUI_PORT=8766 GUI_WINPOS=120,80 node gui-server.mjs     a second worker: own port, own window
import { chromium } from "@playwright/test";
import http from "node:http";

const UI = process.env.PYITE_UI || "http://localhost:8080";
const PORT = +(process.env.GUI_PORT || 8765);
const sleep = ms => new Promise(r => setTimeout(r, ms));
for (const sig of ["SIGTERM", "SIGINT"]) process.on(sig, async () => { await browser?.close().catch(() => {}); process.exit(0); });
let browser;
browser = await chromium.launch({headless: process.argv.includes("--headless"), args: ["--window-size=1600,1000", `--window-position=${process.env.GUI_WINPOS || "0,0"}`]});
const HEADLESS = process.argv.includes("--headless");
const ctx = await browser.newContext({viewport: HEADLESS ? {width: 1600, height: 1000} : null});   // headed: follow the real window size
// The page may load the UI and its pinned CDN libraries, nothing else.
await ctx.route("**/*", r => {
  const u = r.request().url();
  return (u.startsWith(UI) || u.startsWith("ws") || u.startsWith("https://cdn.jsdelivr.net/") ||
    u.startsWith("https://cdnjs.cloudflare.com/") || u.startsWith("data:")) ? r.continue() : r.abort();
});
let page;
async function newPage() { page = await ctx.newPage(); page.on("dialog", d => d.accept()); page.on("close", () => { page = null; }); }
await newPage();
let labId = null, count = 0;   // count: learner actions done, so a harness can tell a real run from an invented report

const tail = (s, n = 45) => s.replace(/ /g, " ").split("\n").map(l => l.trimEnd()).filter((l, i, a) => l || a[i - 1]).slice(-n).join("\n");
const enabled = async sel => page.locator(sel).isEnabled().catch(() => false);
async function waitRunning(want, secs = 240) {
  for (let i = 0; i < secs; i++) {
    const stop = await enabled("#btnStop"), start = await enabled("#btnStart");
    if (want ? (stop && !start) : (start && !stop)) return true;
    await sleep(1000);
  }
  return false;
}
async function termOf(node) {
  await page.evaluate(n => openTerm(n, "cli"), node);   // same as opening the node's CLI tab
  const pane = page.locator(`.nodepanel:has(h3:text-is("${node}")) .termpane[data-mode="cli"]`).first();
  await pane.waitFor({state: "visible", timeout: 10000});
  // wait for the node's prompt: a fresh terminal needs a few seconds to connect
  for (let i = 0; i < 40; i++) {
    // a prompt on one of the last lines (SR Linux keeps a clock/status bar under its prompt)
    const lines = (await pane.innerText()).replace(/\u00a0/g, " ").trimEnd().split("\n").slice(-3);
    if (lines.some(l => /[#>$]\s*$/.test(l)) && !lines.some(l => /connecting/i.test(l))) break;
    await sleep(500);
  }
  return pane;
}
async function focusTerm(node) { const pane = await termOf(node); await pane.locator("textarea").first().focus(); return pane; }
// The terminal's own xterm buffer (scrollback included), with wrapped rows joined back into whole lines.
// The page only renders the visible rows, so its text can't show what scrolled away.
async function bufLines(node) {
  if (!(await page.evaluate(n => !!terms[`${n}:cli`]?.term, node))) await termOf(node);
  return page.evaluate(n => {
    const t = terms[`${n}:cli`]?.term; if (!t) return [];
    const b = t.buffer.active, out = [];
    for (let i = 0; i < b.length; i++) {
      const l = b.getLine(i); if (!l) continue;
      const s = l.translateToString(true);
      if (l.isWrapped && out.length) out[out.length - 1] += s; else out.push(s);
    }
    while (out.length && !out[out.length - 1].trim()) out.pop();
    return out;
  }, node);
}
// wait until the command's output has stopped changing (sr_cli can take seconds), at most `secs`
async function settle(node, before, secs = 25) {
  let last = "", same = 0;
  for (let i = 0; i < secs * 2; i++) {
    await sleep(500);
    const now = (await bufLines(node)).join("\n"), grew = now.split("\n").length > before + 1;
    same = now === last ? same + 1 : 0; last = now;
    if (grew && same >= 3) return;
  }
}
async function readTerm(node) { return tail((await bufLines(node)).join("\n")); }
// only what appeared since `before` (line count): the command just run and its output, not older scrollback
async function newOutput(node, before) {
  const now = await bufLines(node);
  return tail(now.slice(Math.max(0, Math.min(before, now.length) - 1)).join("\n"), 80);
}
async function blocks() { return page.locator(".wb .codeblock, .codeblock").all(); }

const actions = {
  async open({lab}) {
    labId = lab; await page.goto(`${UI}/#${lab}`);
    await page.waitForFunction(id => typeof lab !== "undefined" && lab && lab.id === id, lab, {timeout: 20000}).catch(() => {});
    await sleep(1500);
    const title = await page.locator("h1").nth(1).innerText().catch(() => lab);
    const running = await page.evaluate(() => !!(lab && lab.running)).catch(() => false);
    return `opened ${lab}: "${title}". Lab is ${running ? "RUNNING" : "stopped"}. Next: run "workbook" to read it.`;
  },
  async workbook() {
    // the rendered workbook, with each runnable code block numbered and its target node shown
    return page.evaluate(() => {
      const root = [...document.querySelectorAll(".codeblock")][0]?.closest(".panel, .wb, .dv-content-container") || document.body;
      let n = 0; const out = [];
      const walk = el => {
        for (const c of el.children) {
          if (c.classList.contains("codeblock")) {
            const sel = c.querySelector("select"), code = c.querySelector("code")?.textContent || "";
            out.push(sel ? `[block ${++n} → node ${sel.value}]\n${code.trimEnd()}\n[/block ${n}]` : "```\n" + code.trimEnd() + "\n```");
          } else if (/^(H[1-4]|P|LI|BLOCKQUOTE|TABLE|PRE)$/.test(c.tagName)) out.push((c.tagName[0] === "H" ? "#".repeat(+c.tagName[1]) + " " : "") + c.innerText.trim());
          else if (c.classList.contains("show") || c.classList.contains("diagram")) out.push("[diagram or animation]");
          else walk(c);
        }
      };
      walk(root); return out.join("\n\n").slice(0, 24000);
    });
  },
  async start() {
    if (await page.evaluate(() => !!(lab && lab.running)).catch(() => false)) return "Lab is already running.";
    await page.click("#btnStart"); const ok = await waitRunning(true);
    return ok ? "Lab started (RUNNING)." : "Start did not finish within 4 minutes.";
  },
  async stop() { await page.click("#btnStop"); await sleep(500); const ok = await waitRunning(false, 120); return ok ? "Lab stopped." : "Stop did not finish."; },
  async reset() { await page.click("#btnReset"); await sleep(2000); const ok = await waitRunning(true); return ok ? "Lab reset to its starting configs (RUNNING)." : "Reset did not finish."; },
  async paste({block, node}) {
    const all = await blocks(); const cb = all[block - 1];
    if (!cb) return `No block ${block}; the workbook has ${all.length} blocks.`;
    const sel = cb.locator("select");
    if (!(await sel.count())) return `Block ${block} is not runnable (no paste button).`;
    if (node) await sel.selectOption(node);
    const target = await sel.inputValue();
    const before = (await bufLines(target)).length;
    await cb.getByRole("button", {name: /paste/}).click(); await sleep(1500);
    await focusTerm(target); await page.keyboard.press("Enter"); await settle(target, before);
    return `pasted block ${block} into ${target} and pressed Enter. New output in ${target}'s terminal:\n${await newOutput(target, before)}`;
  },
  async type({node, text}) {
    const before = (await bufLines(node)).length; await focusTerm(node);
    await page.keyboard.type(text); await page.keyboard.press("Enter"); await settle(node, before);
    return `typed on ${node}. New output:\n${await newOutput(node, before)}`;
  },
  async term({node}) { return readTerm(node); },
  async checks() {
    await page.getByRole("tab", {name: "Checks"}).first().click(); await sleep(500);
    const panel = page.locator(".panel:has(.ckfoot)").first();
    await panel.getByRole("button", {name: /Run checks|Run again/}).click();
    for (let i = 0; i < 120 && (await panel.innerText().catch(() => "")).includes("Running checks"); i++) await sleep(1000);
    await sleep(500); return tail(await page.locator(".panel:has(.ckfoot)").first().innerText(), 60);
  },
};

http.createServer(async (req, res) => {
  let body = ""; for await (const c of req) body += c;
  const verb = req.url.slice(1);
  if (verb === "_count") return res.end(String(count));
  if (verb === "_reset") { count = 0; return res.end("0"); }
  const fn = actions[verb]; if (fn) count++;
  if (!page || page.isClosed()) { await newPage(); if (labId && verb !== "open") await actions.open({lab: labId}); }
  let out;
  try { out = fn ? await fn(body ? JSON.parse(body) : {}) : `unknown action "${verb}". Actions: ${Object.keys(actions).join(", ")}`; }
  catch (e) { out = `ERROR: ${e.message.split("\n")[0]}`; }
  res.end(String(out));
}).listen(PORT, "127.0.0.1", () => console.log(`gui-server on 127.0.0.1:${PORT}, UI ${UI}`));
