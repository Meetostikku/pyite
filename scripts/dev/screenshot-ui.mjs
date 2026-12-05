// Full-size screenshots of the PYITE UI as a given learner, through Chrome DevTools Protocol.
// usage: node scripts/dev/screenshot-ui.mjs <learner-id> docs/img ui-lab=ospf-adjacencies-hellos@10 ui-home=@4
// Uses the Chromium that Playwright installed (~/Library/Caches/ms-playwright); the UI must be running on :8080.
// README screenshots use the demo learner "Fluffhead" (id from GET /api/profiles), never a real name.
import { spawn } from "node:child_process";
import { writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const CHROME = `${process.env.HOME}/Library/Caches/ms-playwright/chromium-1255/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing`;
const [profile, out, ...shots] = process.argv.slice(2);
const W = 1600, H = 1000, BASE = "http://127.0.0.1:8080/";
const port = 9333;
const chrome = spawn(CHROME, ["--headless=new", `--remote-debugging-port=${port}`, `--user-data-dir=${mkdtempSync(join(tmpdir(), "pyite-shot-"))}`,
  `--window-size=${W},${H}`, "--hide-scrollbars", "--force-color-profile=srgb", "about:blank"], {stdio: "ignore"});
const sleep = ms => new Promise(r => setTimeout(r, ms));
let target;
for (let i = 0; i < 50 && !target; i++) {
  await sleep(200);
  try { target = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(t => t.type === "page"); } catch {}
}
const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise(r => ws.addEventListener("open", r, {once: true}));
let seq = 0; const waiting = new Map();
ws.addEventListener("message", e => { const m = JSON.parse(e.data); if (m.id && waiting.has(m.id)) { waiting.get(m.id)(m); waiting.delete(m.id); } });
const cdp = (method, params = {}) => new Promise(r => { const id = ++seq; waiting.set(id, r); ws.send(JSON.stringify({id, method, params})); });

await cdp("Emulation.setDeviceMetricsOverride", {width: W, height: H, deviceScaleFactor: 1, mobile: false});
await cdp("Emulation.setEmulatedMedia", {features: [{name: "prefers-color-scheme", value: "dark"}]});
await cdp("Page.navigate", {url: BASE});
await sleep(1500);
await cdp("Runtime.evaluate", {expression: `localStorage.setItem("pyite-profile", ${JSON.stringify(profile)}); localStorage.setItem("pyite-profile-asked", "1"); true`});
for (const s of shots) {
  const [name, rest] = s.split("="); const [hash, wait] = rest.split("@");
  await cdp("Page.navigate", {url: `${BASE}?shot=${Date.now()}#${hash}`});
  await sleep((+wait || 4) * 1000);
  const {result} = await cdp("Page.captureScreenshot", {format: "png"});
  writeFileSync(join(out, `${name}.png`), Buffer.from(result.data, "base64"));
  console.log("wrote", name);
}
ws.close(); chrome.kill();
