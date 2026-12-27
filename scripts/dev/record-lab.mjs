// Record a lab's Play walkthrough as a narrated video (ICD §6.5; scripts/dev/narrate.py renders the voice).
// usage: node scripts/dev/record-lab.mjs <lab-id> [--base http://127.0.0.1:8080] [--out DIR] [--no-lock] [--fps 25]
//
// 1. Holds the VM's heavy lock (/tmp/pyite-linux-heavy.lock) for the whole run, unless --no-lock.
// 2. Resets the lab (or starts it) unsolved through the UI's API and waits until it is up.
// 3. Opens the lab at 1920x1080 as the demo learner Fluffhead (never a real name), presses Play and grabs
//    frames through the Chrome DevTools screencast until the player reaches "Reset and try it yourself".
// 4. Places each narration clip at the moment the player started it (the player's "pyite-play" events),
//    and muxes frames and audio with ffmpeg into <out>/<lab-id>.mp4 (H.264 + AAC), with the
//    captions the player showed as <out>/<lab-id>.vtt.
// --still 6:20,11:8 takes 1920x1080 stills instead (<out>/<lab-id>.step6.png: step 6, 20 s into it) of the
// running lab as it is, without the lock or a reset: for reviewing the look before a recording.
// The page runs in Play's video mode (?video=1): one visual fills the frame, captions under it.
//
// Replay, to record with no VM (ICD §6.5 "Video replay"):
// --capture       one quick real run in the VM (lock, reset unsolved): every step that needs the lab (run:,
//                 solve:, check:, test:) is done through the API at the time the narrated walkthrough would
//                 reach it, and the outputs are saved as <out>/<lab-id>.runs.json. No video.
// --replay [FILE] records against any PYITE UI server with no lab (the Mac's scripts/ui-tests/serve.py) in
//                 Play's replay mode: terminals show the saved outputs. No lock, no reset. FILE defaults to
//                 <out>/<lab-id>.runs.json; a step with no saved run stops the recording (the real-runs rule).
// --viewer        a big lab's narrated video instead (labctl/ui/viewer-video.js): the viewer's ?video=1, one
//                 chapter of the lab's `video:` per recording (--part N, written as <lab-id>.part-N.mp4).
//                 With --capture: start the lab if it isn't running (and stop it after), open the viewer of
//                 the running lab's UI (--base) with this checkout's viewer files (--ui-from, default this
//                 checkout's labctl/ui) and keep every answer the lab gives while it walks --flows a,b,c
//                 (default every chapter's flows): <out>/<lab-id>.runs.json, which --replay plays back.
// Needs Playwright (scripts/ui-tests: npm ci) and ffmpeg on the Mac. Videos are not committed to git.
import { spawn, spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import { existsSync, mkdirSync, mkdtempSync, writeFileSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(join(here, "../ui-tests/package.json"));
const { chromium } = require("playwright");

const args = process.argv.slice(2);
const opt = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args.splice(i, 2)[1] : d; };
const flag = k => { const i = args.indexOf(k); return i >= 0 ? (args.splice(i, 1), true) : false; };
const BASE = opt("--base", "http://127.0.0.1:8080").replace(/\/$/, "");
const OUT = resolve(opt("--out", "."));
const FPS = +opt("--fps", "25");
const LOCK = !flag("--no-lock");
const STILLS = (opt("--still", "") || "").split(",").filter(Boolean).map(x => x.split(":").map(Number));
const CAPTURE = flag("--capture");
const VIEWER = flag("--viewer");
const UI_FROM = resolve(opt("--ui-from", join(here, "../../labctl/ui")));
const FLOWS = opt("--flows", "");
const CAP_FILTER = opt("--capture-filter", "OSPF");   // a protocols.yaml preset or a BPF, for --capture's packet decodes
const CAP_HOLD = +opt("--capture-hold", "45");   // seconds of the unfixed lab captured before the first solve (a Dead interval and more)
let PART = null;   // --part N: one Part of a lesson (the N-th teaching ## section), written as <lab>.part-N.mp4
{ const i = args.indexOf("--part"); if (i >= 0) PART = +args.splice(i, 2)[1]; }
let REPLAY = null;
{ const i = args.indexOf("--replay"); if (i >= 0) { const v = args[i + 1]; REPLAY = v && !v.startsWith("--") && args.length > i + 2 ? args.splice(i, 2)[1] : (args.splice(i, 1), "auto"); } }
const [LAB] = args;
if (!LAB) { console.error("usage: record-lab.mjs <lab-id> [--base URL] [--out DIR] [--no-lock] [--fps N]"); process.exit(2); }
const W = 1920, H = 1080, LEARNER = "Fluffhead";
const RUNS = REPLAY && REPLAY !== "auto" ? resolve(REPLAY) : join(OUT, `${LAB}.runs.json`);
if (CAPTURE && (REPLAY || STILLS.length)) { console.error("--capture records nothing: not with --replay or --still"); process.exit(2); }
let replayData = null;
if (REPLAY) {
  try { replayData = JSON.parse(readFileSync(RUNS, "utf8")); } catch (e) {
    if (!existsSync(RUNS)) replayData = {lab: LAB, captured: "none (a lesson with no lab steps)", steps: {}};   // a step that needs one stops the recording
    else { console.error(`--replay: can't read ${RUNS} (${e.message}); run --capture first`); process.exit(2); } }
  if (replayData.lab !== LAB) { console.error(`--replay: ${RUNS} is for ${replayData.lab}, not ${LAB}`); process.exit(2); }
}
const sleep = ms => new Promise(r => setTimeout(r, ms));
const api = async (path, body) => {
  const r = await fetch(BASE + "/api" + path, body === undefined ? {} :
    {method: "POST", headers: {"Content-Type": "application/json"}, body: JSON.stringify(body)});
  const j = await r.json(); if (!r.ok) throw new Error(`${path}: ${j.error || r.status}`); return j;
};
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

// ---- the heavy lock, held by a shell in the VM until we close its stdin
let lock = null;
if (LOCK && !STILLS.length && !REPLAY) {
  lock = spawn("limactl", ["shell", "pyite", "--", "flock", "/tmp/pyite-linux-heavy.lock", "sh", "-c", "echo locked; cat >/dev/null"],
    {stdio: ["pipe", "pipe", "inherit"]});
  log("waiting for the heavy lock");
  await new Promise((ok, no) => { lock.stdout.on("data", d => String(d).includes("locked") && ok()); lock.on("exit", no); });
}
const unlock = () => { if (lock) { lock.stdin.end(); lock = null; } };
process.on("exit", unlock);

try {
  // ---- the learner and the lab
  let prof = (await api("/profiles")).find(p => p.name === LEARNER);
  if (!prof) prof = await api("/profiles", {name: LEARNER});
  const pid = prof.id;
  const lab = await api(`/labs/${LAB}`);
  if (STILLS.length && !lab.running) throw new Error("--still needs the lab running");
  const fresh = !STILLS.length && !REPLAY && !(VIEWER && lab.running);   // a recording or a capture starts from the lab reset unsolved (a big lab's viewer capture: as it runs)
  const startedHere = VIEWER && CAPTURE && !lab.running && !flag("--keep-lab");
  if (fresh) log(`${LAB}: ${lab.running ? "running, resetting it unsolved" : "starting it unsolved"}`);
  if (fresh) await api(`/labs/${LAB}/${lab.running ? "reset" : "start"}`, {profile: pid, others: "keep"});
  for (let i = 0; fresh; i++) {
    await sleep(3000);
    const job = await api(`/labs/${LAB}/job`);
    if (job.state && job.state !== "running" && job.state !== "queued") { if (job.state !== "done") throw new Error(`lab job: ${JSON.stringify(job)}`); break; }
    if (!job.state && (await api(`/labs/${LAB}`)).running && i > 2) break;
    if (i > 300) throw new Error("the lab did not come up in 15 minutes");
  }
  log(REPLAY ? `replay: ${RUNS} (captured ${replayData.captured})` : "lab is up");
  const narr = await api(`/labs/${LAB}/narration`);
  const nv = narr.clips ? narr : null;
  log(`narration: ${nv ? `${Object.keys(nv.clips).length} clips, ${nv.voice}` : "none: the video will be silent"}`);

  // ---- record
  const browser = await chromium.launch({args: ["--autoplay-policy=no-user-gesture-required", "--mute-audio", "--hide-scrollbars"]});
  const ctx = await browser.newContext({viewport: {width: W, height: H}, deviceScaleFactor: 1, colorScheme: "dark"});
  if (VIEWER && CAPTURE) await ctx.route(/\/viewer[^/?]*\.(js|css|html)(\?|$)/, async route => {   // this checkout's viewer on the lab's UI
    const f = join(UI_FROM, new URL(route.request().url()).pathname.replace(/^\//, ""));
    if (!existsSync(f)) return route.continue();
    await route.fulfill({body: readFileSync(f), contentType: f.endsWith(".js") ? "text/javascript" : f.endsWith(".css") ? "text/css" : "text/html"});
  });
  await ctx.addInitScript(([id, replay, cap]) => {
    if (cap) window.PYITE_CAPTURE = true;
    localStorage.setItem("pyite-profile", id); localStorage.setItem("pyite-profile-asked", "1");
    // the video's topology draws only what a step's card draws: no live traffic lanes, flood fans or peering chips
    localStorage.setItem("pyite.layers", JSON.stringify({links: "off", cp: false, ifnames: true, peer: Object.fromEntries(
      ["ospf", "ospf6", "isis", "bgp", "ldp", "msdp", "pim", "bfd", "lacp", "vrrp", "ptp", "ntp"].map(k => [k, false]))}));
    window.addEventListener("pyite-play", e => window.pyiteEvent && window.pyiteEvent({...e.detail, wall: Date.now()}));
    if (replay) window.PYITE_REPLAY = replay;
  }, [pid, replayData, VIEWER && CAPTURE]);
  const events = []; let ended, failed = null;
  const done = new Promise(r => ended = r);
  await ctx.exposeBinding("pyiteEvent", (_, d) => {
    events.push(d);
    if (d.kind === "error") { failed = d.text; ended(); }
    if (d.kind === "step" || d.kind === "start") log(d.kind, d.step ?? "", d.steps ?? "");
    if (d.kind === "chapter") log("flow", d.flow, d.seen === false ? "(not seen on the wire: the walk shows the model only)" : "");
    if (d.kind === "end") ended();
  });
  const page = await ctx.newPage();
  const vflows = VIEWER && CAPTURE ? (FLOWS || ((lab.video || {}).chapters || []).flatMap(c => c.flows).join(",") || localVideoFlows()) : "";
  await page.goto(VIEWER ? `${BASE}/viewer.html?video=1${REPLAY ? "&replay=1" : ""}${CAPTURE ? `&capture=1&flows=${vflows}` : ""}${PART ? `&part=${PART}` : ""}#${LAB}`
    : `${BASE}/?video=1${REPLAY ? "&replay=1" : ""}${PART ? `&part=${PART}` : ""}#${LAB}`);
  await page.waitForSelector(VIEWER ? "#vVideo" : ".panel.md", {timeout: 60000, state: VIEWER ? "attached" : "visible"});   // a reading lesson has no Play button: play() below
  await sleep(4000);   // panels, topology and workbook settle
  if (VIEWER && CAPTURE) {
    log(`capturing ${vflows}`);
    await page.evaluate(() => window.pyiteVideo.start());
    await Promise.race([done, sleep(3600 * 1000)]);
    if (failed) throw new Error(failed);
    const got = await page.evaluate(() => window.pyiteVideo.captured());
    await browser.close();
    mkdirSync(dirname(RUNS), {recursive: true});
    let runs = {lab: LAB, captured: new Date().toISOString(), base: BASE, flows: vflows.split(","), api: got};
    if (FLOWS && existsSync(RUNS)) {   // --flows: these flows captured again, into the saved run's other flows
      const old = JSON.parse(readFileSync(RUNS, "utf8"));
      if (old.lab === LAB) runs = {...runs, captured: `${old.captured}; ${FLOWS} ${runs.captured}`,
        flows: [...new Set([...(old.flows || []), ...runs.flows])], api: {...old.api, ...got}};
    }
    writeFileSync(RUNS, JSON.stringify(runs, null, 1));
    log(`wrote ${RUNS} (${Object.keys(got).length} answers)`);
    if (startedHere) { log("stopping the lab this capture started"); await api(`/labs/${LAB}/stop`, {profile: pid}).catch(e => log("stop:", e.message)); }
    unlock();
    process.exit(0);
  }
  if (CAPTURE) {
    await capture(page, nv, pid);
    await browser.close(); unlock();
    process.exit(0);
  }
  if (STILLS.length) {
    await page.evaluate(() => playLab());   // the Play button, which a reading lesson hides
    await page.waitForSelector("#vstage", {timeout: 30000}); await sleep(2000);
    mkdirSync(OUT, {recursive: true});
    for (const [step, secs] of STILLS) {
      await page.evaluate(n => { const s = document.querySelector("#player .pscrub"); s.value = n; s.dispatchEvent(new Event("input")); }, step);
      await sleep((secs || 6) * 1000);
      const png = join(OUT, `${LAB}.step${step}.png`);
      await page.screenshot({path: png}); log(`wrote ${png}`);
    }
    await browser.close();
    process.exit(0);
  }

  const work = mkdtempSync(join(tmpdir(), `pyite-rec-${LAB}-`));
  const frames = [];   // [wall ms, file]
  const cdp = await ctx.newCDPSession(page);
  let n = 0, last = null;
  cdp.on("Page.screencastFrame", async f => {
    const file = join(work, `f${String(n++).padStart(6, "0")}.jpg`);
    writeFileSync(file, Buffer.from(f.data, "base64"));
    frames.push([f.metadata.timestamp * 1000, file]); last = Date.now();
    cdp.send("Page.screencastFrameAck", {sessionId: f.sessionId}).catch(() => {});
  });
  await cdp.send("Page.startScreencast", {format: "jpeg", quality: 92, maxWidth: W, maxHeight: H, everyNthFrame: 1});
  const t0 = Date.now();
  await sleep(1500);
  await page.evaluate(v => v ? window.pyiteVideo.start() : playLab(), VIEWER);   // the Play button, which a reading lesson hides
  await Promise.race([done, sleep(3 * 3600 * 1000)]);
  if (failed) throw new Error(failed);
  await sleep(4000);   // the end card: "Reset and try it yourself"
  await cdp.send("Page.stopScreencast");
  const t1 = Date.now();
  await browser.close();
  unlock();
  const gaps = frames.slice(1).map(([t], i) => t - frames[i][0]);
  log(`recorded ${((t1 - t0) / 1000).toFixed(0)} s, ${frames.length} frames (${(frames.length / ((t1 - t0) / 1000)).toFixed(1)}/s, longest gap ${(Math.max(0, ...gaps) / 1000).toFixed(1)} s)`);

  // ---- frames → a constant-rate video: each frame shown until the next (screencast frames come on change only)
  const concat = frames.map(([t, f], i) => {
    const next = i + 1 < frames.length ? frames[i + 1][0] : t1;
    return `file '${f}'\nduration ${Math.max(0.001, (next - t) / 1000).toFixed(3)}`;
  }).join("\n") + `\nfile '${frames.at(-1)[1]}'\n`;
  writeFileSync(join(work, "frames.txt"), concat);
  const start = frames[0][0];

  // ---- narration clips at their start times
  const clips = events.filter(e => e.kind === "clip");
  const inputs = [], filters = [];
  for (const [i, c] of clips.entries()) {
    const file = join(work, `c${i}.mp3`);
    const r = await fetch(`${BASE}/api/labs/${LAB}/narration/${c.file}`);
    writeFileSync(file, Buffer.from(await r.arrayBuffer()));
    inputs.push("-i", file);
    const ms = Math.max(0, Math.round(c.wall - start));
    filters.push(`[${i + 1}:a]aresample=48000,adelay=${ms}|${ms}[a${i}]`);
  }
  mkdirSync(OUT, {recursive: true});
  const NAME = PART ? `${LAB}.part-${PART}` : LAB;
  const mp4 = join(OUT, `${NAME}.mp4`);
  const ff = ["-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", join(work, "frames.txt"), ...inputs];
  if (clips.length) {
    filters.push(`${clips.map((_, i) => `[a${i}]`).join("")}amix=inputs=${clips.length}:normalize=0:dropout_transition=0[aout]`);
    ff.push("-filter_complex", filters.join(";"), "-map", "0:v", "-map", "[aout]", "-c:a", "aac", "-b:a", "128k");
  }
  ff.push("-vf", `fps=${FPS},scale=${W}:${H}:flags=lanczos,format=yuv420p`, "-c:v", "libx264", "-preset", "medium", "-crf", "20",
    "-tune", "stillimage", "-movflags", "+faststart", "-shortest", mp4);
  // -vf and -filter_complex can't be mixed: fold the video chain into the graph when there is audio
  if (clips.length) {
    const vf = ff.indexOf("-vf"); const chain = ff.splice(vf, 2)[1];
    const fc = ff.indexOf("-filter_complex"); ff[fc + 1] = `[0:v]${chain}[vout];` + ff[fc + 1];
    ff[ff.indexOf("0:v")] = "[vout]";
  }
  const r = spawnSync("ffmpeg", ff, {stdio: "inherit"});
  if (r.status) throw new Error("ffmpeg failed");

  // ---- captions: each caption from its event until the next one
  const caps = events.filter(e => e.kind === "caption");
  const ts = ms => { const s = Math.max(0, ms) / 1000; const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
    return `${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}:${(s % 60).toFixed(3).padStart(6, "0")}`; };
  const cues = caps.map((c, i) => ({from: c.wall - start, to: (caps[i + 1]?.wall ?? t1) - start, text: c.text})).filter(c => c.text);
  writeFileSync(join(OUT, `${NAME}.vtt`), "WEBVTT\n\n" + cues.map((c, i) => `${i + 1}\n${ts(c.from)} --> ${ts(c.to)}\n${c.text}\n`).join("\n"));
  writeFileSync(join(OUT, `${NAME}.events.json`), JSON.stringify({lab: LAB, start, end: t1, narration: nv && nv.voice, events}, null, 1));
  rmSync(work, {recursive: true, force: true});
  log(`wrote ${mp4} and ${NAME}.vtt`);
} finally { unlock(); }
process.exit(0);

// every chapter's flows from this checkout's lab.yaml, for a capture against a UI that doesn't serve `video:` yet
function localVideoFlows() {
  const py = `import sys, yaml, pathlib
for p in pathlib.Path(sys.argv[1]).glob("labs/**/lab.yaml"):
    t = p.read_text()
    if "video:" not in t: continue
    d = yaml.safe_load(t)
    if p.parent.name == sys.argv[2] or "big-" + p.parent.name == sys.argv[2]:
        print(",".join(f for c in d["video"]["chapters"] for f in c["flows"]))`;
  const venv = [join(here, "../../.venv/bin/python"), join(process.env.HOME, "Workspace/pyite/.venv/bin/python")].find(existsSync) || "python3";
  const r = spawnSync(venv, ["-c", py, join(here, "../.."), LAB], {encoding: "utf8"});
  if (!r.stdout.trim()) throw new Error(`no video: chapters found for ${LAB}; give --flows`);
  return r.stdout.trim();
}

// --capture: do each step's lab actions at the moment the walkthrough would, and save what came back
async function capture(page, nv, pid) {
  await page.evaluate(() => { if (!panel("workbook")) openPanel("workbook", "workbook", "Workbook", {}); });
  await sleep(1500);
  const steps = await page.evaluate(() => window.pyitePlayNeeds && window.pyitePlayNeeds());
  if (!steps) throw new Error("this UI has no Play replay support (play.js pyitePlayNeeds)");
  const bad = steps.filter(s => s.link || s.until || s.capture);
  if (bad.length) throw new Error(`steps ${bad.map(s => s.i + 1).join(", ")} use link/until/capture, which replay can't show`);
  const lab = await api(`/labs/${LAB}`);
  const clip = s => ((nv && nv.clips[s.say.trim()]) || {}).seconds || s.say.length / 15;   // ~15 characters a second unrendered
  const at = []; steps.reduce((t, s) => (at.push(t), t + clip(s) + s.wait), 0);   // when each step starts in the video
  const saved = {}; let solvedAt = null;   // before the first solve the lab doesn't change: no need to wait
  // the real packets, decoded (pdu.py through /capture?detail=pdu), on one end of every link, for the whole pass
  const t0 = Date.now(), packets = [], ctl = new AbortController(), streams = [];
  for (const l of lab.links || []) {
    const kind = n => (lab.nodes.find(x => x.id === n) || {}).kind;   // a router's end: FRR first (its interface names are plain)
    const ends = [[l.a, l.a_if], [l.b, l.b_if]].filter(([n]) => kind(n) !== "host").sort(([m], [n]) => (kind(m) === "frr" ? 0 : 1) - (kind(n) === "frr" ? 0 : 1));
    const [node, iface] = ends[0] || [];
    if (!node) continue;
    streams.push((async () => {
      try {
        const r = await fetch(`${BASE}/api/labs/${LAB}/capture?node=${node}&iface=${iface}&filter=${encodeURIComponent(CAP_FILTER)}&detail=pdu`, {signal: ctl.signal});
        let buf = "";
        for await (const chunk of r.body) {
          buf += Buffer.from(chunk).toString(); let i;
          while ((i = buf.indexOf("\n")) >= 0) {
            const line = buf.slice(0, i); buf = buf.slice(i + 1);
            try { const d = JSON.parse(line); if (d.pdu) packets.push({t: +((Date.now() - t0) / 1000).toFixed(2), link: `${node}:${iface}`, ...d}); } catch {}
          }
        }
      } catch {}
    })());
  }
  await sleep(3000);   // the captures are listening before the first step
  for (const s of steps) {
    if (!(s.run || s.solve || s.check || s.test)) continue;
    if (solvedAt) { const due = solvedAt.wall + (at[s.i] - solvedAt.video) * 1000; if (due > Date.now()) await sleep(due - Date.now()); }
    const r = saved[s.i] = {};
    if (s.run) {
      const shell = s.run.shell;
      const out = [];
      for (const cmd of s.run.cmd.split("\n").filter(c => c.trim())) out.push((await api(`/labs/${LAB}/exec`, {node: s.run.node, cmd, shell})).out);
      r.run = {node: s.run.node, cmd: s.run.cmd, out, since_solve: solvedAt ? +((Date.now() - solvedAt.wall) / 1000).toFixed(1) : null};
    }
    if (s.test) {
      const t = (lab.tests || []).find(t => t.name === s.test); if (!t) throw new Error(`step ${s.i + 1}: no test named ${s.test}`);
      r.test = {name: t.name, node: t.node, cmd: t.cmd, out: (await api(`/labs/${LAB}/exec`, {node: t.node, cmd: t.cmd, shell: true})).out};
    }
    if (s.solve && !solvedAt) {   // the broken lab on the wire first: a few Hello and retransmit intervals of it
      const hold = t0 + CAP_HOLD * 1000 - Date.now(); if (hold > 0) { log(`capturing the unfixed lab for ${Math.round(hold / 1000)} s`); await sleep(hold); }
    }
    if (s.solve) { r.solve = {task: s.solve, result: await api(`/labs/${LAB}/solve`, {task: s.solve, profile: pid})}; solvedAt = {wall: Date.now(), video: at[s.i]}; }
    if (s.check) r.check = (await api(`/labs/${LAB}/check`, {profile: pid})).results;
    log(`step ${s.i + 1}: ${Object.keys(r).join(", ")}`);
  }
  await sleep(12000);   // one more Hello interval on every link
  ctl.abort(); await Promise.allSettled(streams);
  mkdirSync(dirname(RUNS), {recursive: true});
  writeFileSync(RUNS, JSON.stringify({lab: LAB, captured: new Date().toISOString(), base: BASE, steps: saved,
    solved_t: solvedAt ? +((solvedAt.wall - t0) / 1000).toFixed(2) : null, packets}, null, 1));   // packets before solved_t: the broken lab
  log(`wrote ${RUNS} (${packets.length} packets decoded)`);
}   // the screencast session can keep node alive after the browser closes
