// Run every preview lab's strict test (selftest.html) in a real browser engine and fail on any problem.
//   node browser/tests/verify.mjs [chromium|firefox|webkit] [--headed] [--labs a,b]
// Uses the Playwright that scripts/ui-tests installs (npm ci there first). For Safari itself, which
// Playwright cannot drive, open selftest.html?report=1 in Safari while serve.mjs runs (README.md).
import {createRequire} from "node:module";
import {spawn} from "node:child_process";
import path from "node:path";
import {fileURLToPath} from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(path.join(here, "..", "..", "scripts", "ui-tests", "package.json"));
const pw = require("playwright");
const args = process.argv.slice(2);
const engine = args.find(a => ["chromium", "firefox", "webkit"].includes(a)) || "chromium";
const labs = args.includes("--labs") ? args[args.indexOf("--labs") + 1] : "";
const port = 8790 + Math.floor(Math.random() * 100);

const srv = spawn(process.execPath, [path.join(here, "serve.mjs"), path.join(here, "..", "dist"), String(port), "/try/"], {stdio: ["ignore", "pipe", "inherit"]});
await new Promise(r => srv.stdout.once("data", r));
const browser = await pw[engine].launch({headless: !args.includes("--headed")});
let ok = false;
try {
  const page = await browser.newPage();
  page.on("console", m => console.log(`[${engine}]`, m.text()));
  await page.goto(`http://127.0.0.1:${port}/try/selftest.html${labs ? "?labs=" + labs : ""}`);
  await page.waitForFunction(() => window.selftest && window.selftest.done, null, {timeout: 15 * 60 * 1000, polling: 1000});
  const r = await page.evaluate(() => window.selftest);
  ok = r.ok;
  console.log(JSON.stringify({engine, ok: r.ok, boot_ms: r.boot_ms, ms: r.ms,
    labs: r.labs.map(l => ({id: l.id, ok: l.ok, start_ms: l.start_ms, checks: (l.checks || []).length}))}, null, 1));
} finally {
  await browser.close();
  srv.kill();
}
process.exit(ok ? 0 : 1);
