// Run every preview lab's strict test (selftest.html) in a real browser engine and fail on any problem.
//   node browser/tests/verify.mjs [chromium|firefox|webkit] [--headed] [--labs a,b]
// Uses the Playwright that scripts/ui-tests installs (npm ci there first). For Safari itself, which
// Playwright cannot drive, open selftest.html?report=1 in Safari while serve.mjs runs (README.md).
import {createRequire} from "node:module";
import {spawn} from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import {fileURLToPath} from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(path.join(here, "..", "..", "scripts", "ui-tests", "package.json"));
const pw = require("playwright");
const args = process.argv.slice(2);
const engine = args.find(a => ["chromium", "firefox", "webkit"].includes(a)) || "chromium";
const labs = args.includes("--labs") ? args[args.indexOf("--labs") + 1] : "";

const srv = spawn(process.execPath, [path.join(here, "serve.mjs"), path.join(here, "..", "dist"), "0", "/try/"], {stdio: ["ignore", "pipe", "inherit"]});
// port 0: serve.mjs binds a free port and names it on its first line, so two runs on one machine never collide (#2863)
const port = +(await new Promise(r => srv.stdout.once("data", r))).toString().match(/127\.0\.0\.1:(\d+)/)[1];
// WebKit runs each lab in a browser of its own (#2855): in one WebKit process the emulator slows down as it runs more
// guest code (a lab that starts in 20 s takes 250 s ten labs later, and the 299 s start limit kills it), while a fresh
// process is fast again. Chromium shows no such slowdown, so it keeps one page for all its labs.
const all = labs ? labs.split(",") : JSON.parse(fs.readFileSync(path.join(here, "..", "dist", "labs", "index.json"))).labs.map(l => l.id);
const runs = engine === "webkit" ? all : [labs];
const res = {ok: true, ms: 0, labs: []};
try {
  for (const sel of runs) {
    const browser = await pw[engine].launch({headless: !args.includes("--headed")});
    try {
      const page = await browser.newPage();
      page.on("console", m => console.log(`[${engine}]`, m.text()));
      await page.goto(`http://127.0.0.1:${port}/try/selftest.html${sel ? "?labs=" + sel : ""}`);
      await page.waitForFunction(() => window.selftest && window.selftest.done, null, {timeout: 60 * 60 * 1000, polling: 1000});
      const r = await page.evaluate(() => window.selftest);
      res.ok = res.ok && r.ok; res.ms += r.ms; if (res.boot_ms === undefined) res.boot_ms = r.boot_ms;
      res.labs.push(...r.labs);
    } finally {
      await browser.close();
    }
  }
  console.log(JSON.stringify({engine, ok: res.ok, boot_ms: res.boot_ms, ms: res.ms,
    labs: res.labs.map(l => ({id: l.id, ok: l.ok, start_ms: l.start_ms, checks: (l.checks || []).length}))}, null, 1));
} finally {
  srv.kill();
}
process.exit(res.ok ? 0 : 1);
