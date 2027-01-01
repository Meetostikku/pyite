// Walk every preview lab through the real page the way a learner does: the index lists it, Start shows the
// progress line and brings the lab up, a node's terminal answers, Run checks shows the open tasks, Apply
// solution, and Run checks again passes everything.
//   node browser/tests/ui.mjs [chromium|firefox|webkit] [--headed] [--labs a,b] [--shots dir]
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
const only = args.includes("--labs") ? args[args.indexOf("--labs") + 1].split(",") : null;
const shots = args.includes("--shots") ? args[args.indexOf("--shots") + 1] : null;
const port = 8890 + Math.floor(Math.random() * 100);
const fail = [];
let at = "index";   // the lab being checked, so a page error says where it happened (#2981)
const check = (ok, what) => { console.log(`${ok ? "ok  " : "FAIL"} ${what}`); if (!ok) fail.push(what); };

const srv = spawn(process.execPath, [path.join(here, "serve.mjs"), path.join(here, "..", "dist"), String(port), "/try/"], {stdio: ["ignore", "pipe", "inherit"]});
await new Promise(r => srv.stdout.once("data", r));
const launch = async () => {
  const b = await pw[engine].launch({headless: !args.includes("--headed")});
  const p = await b.newPage({viewport: {width: 1600, height: 1000}});
  p.on("dialog", d => d.accept());
  p.on("pageerror", e => { const m = `${at}: page error: ${e.message}`; console.log("FAIL " + m); fail.push(m); });
  return [b, p];
};
let [browser, page] = await launch();
try {
  const base = `http://127.0.0.1:${port}/try/`;   // under a sub-path, as on the site (#2780)
  await page.goto(base);
  await page.waitForSelector("details.topic");
  const mdir = path.join(here, "..", "modules");   // one file per module (modules.py)
  const want = fs.readdirSync(mdir).filter(f => f.endsWith(".json"))
    .reduce((n, f) => n + JSON.parse(fs.readFileSync(path.join(mdir, f), "utf8")).labs.length, 0);
  // the index draws its cards from a fetch after the page loads: count them once they are all there (#2944)
  await page.waitForFunction(n => document.querySelectorAll("a.card").length >= n, want, {timeout: 30000}).catch(() => {});
  const cards = await page.locator("a.card").evaluateAll(as => as.map(a => a.getAttribute("href")));
  check(cards.length === want, `index lists ${cards.length} of the ${want} labs in browser/modules`);
  // one section per topic (browser/topics.json), only the first one open
  const topics = await page.locator("details.topic").evaluateAll(ds => ds.map(d => d.open));
  check(topics.length > 1 && topics[0] && topics.slice(1).every(o => !o), `index: ${topics.length} topic sections, the first open`);
  if (shots) { fs.mkdirSync(shots, {recursive: true}); await page.screenshot({path: path.join(shots, "index.png")}); }
  for (const href of cards) {
    const id = decodeURIComponent(href.split("#")[1]);
    if (only && !only.includes(id)) continue;
    at = id;
    const spec = await (await fetch(base + `labs/${id}.json`)).json();
    // WebKit gets slower the more emulated code one process has run, so later labs miss the start wait: each
    // lab gets a fresh browser there, as in verify.mjs (#2855, #2926)
    if (engine === "webkit") { await browser.close(); [browser, page] = await launch(); }
    await page.goto(base + href);
    await page.reload();
    await page.waitForSelector("#btnStart:not([disabled])");
    check(/Start in your browser/.test(await page.textContent("#btnStart")) || /▶ Start/.test(await page.textContent("#btnStart")), `${id}: Start button names the browser`);
    check(await page.locator("#blBanner").isVisible(), `${id}: PREVIEW banner`);
    await page.click("#btnStart");
    await page.waitForSelector("#blProgress:not([hidden])", {timeout: 10000});
    check(true, `${id}: progress line shows`);
    await page.waitForFunction(() => document.querySelector("#state").textContent === "running", null, {timeout: 120000});
    check(true, `${id}: running`);
    // a terminal on the first node
    const node = spec.first;
    await page.locator(".topo svg [data-node]").first().waitFor();   // the map (topo-svg.js) has drawn its nodes
    await page.evaluate(n => window.openPanel ? null : n, node);
    const termOk = await page.evaluate(async n => {
      // the same WebSocket the node page opens
      return await new Promise(res => {
        const ws = new WebSocket(`ws://${location.host}/api/labs/${location.hash.slice(1)}/term?node=${n}&mode=shell&cols=80&rows=24`);
        let out = "";
        ws.onopen = () => setTimeout(() => ws.send(new TextEncoder().encode("hostname\r")), 800);
        ws.onmessage = e => { out += new TextDecoder().decode(e.data); if (out.split(n).length > 3) { ws.close(); res(true); } };
        setTimeout(() => { ws.close(); res(out); }, 15000);
      });
    }, node);
    check(termOk === true, `${id}: terminal on ${node} answers (${termOk === true ? "" : JSON.stringify(termOk).slice(-120)})`);
    // checks before and after the solution
    await page.locator(".dv-tab", {hasText: /^Checks$/}).first().click();
    await page.locator("button.go", {hasText: /Run checks|Run again/}).first().click();
    const before = await page.waitForSelector("text=/\\d+\\/\\d+ passed/", {timeout: 120000}).then(e => e.textContent());
    const [pb, nb] = before.split(" ")[0].split("/").map(Number);
    check(pb < nb, `${id}: before the solution ${before}`);
    if (shots) await page.screenshot({path: path.join(shots, `${id}-before.png`)});
    await page.click("#btnSolve");
    await page.waitForTimeout(2000);
    let after = "";
    // as selftest.html and test-labs.py (WAIT): a protocol may need a while after the solution (an OSPF DR/BDR
    // election under v86), so run the checks again until all pass or 180 s go by (#2844)
    const until = Date.now() + 180000;
    for (;;) {
      await page.locator("button.go", {hasText: /Run again|Run checks/}).first().click();
      await page.waitForTimeout(500);
      after = await page.waitForSelector("text=/\\d+\\/\\d+ passed/", {timeout: 120000}).then(e => e.textContent());
      const [p, n] = after.split(" ")[0].split("/").map(Number);
      if (p === n || Date.now() > until) break;
      await page.waitForTimeout(3000);
    }
    const [pa, na] = after.split(" ")[0].split("/").map(Number);
    check(pa === na, `${id}: after the solution ${after}`);
    if (shots) await page.screenshot({path: path.join(shots, `${id}-after.png`)});
  }
} catch (e) { fail.push(`${at}: ${e.stack || e}`); console.log(e); }
await browser.close();
srv.kill();
for (const f of fail) console.log("failed: " + f.split("\n")[0]);   // each failure once more above the count (#2981)
console.log(fail.length ? `${fail.length} FAILED (${engine})` : `ALL PASS (${engine})`);
process.exit(fail.length ? 1 : 0);
