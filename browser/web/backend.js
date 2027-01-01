// The browser labs' stand-in for PYITE's UI server (labctl/pyite/ui_server.py). The real UI (labctl/ui, copied
// unchanged into lab/) calls /api/… with fetch and opens terminals with WebSocket. This file answers both in
// the page: read-only answers from api.json (written at build time by browser/apisnap.py from ui_server's
// own routes), and live ones from the lab running in the browser VM (vm.js). Nothing leaves this site.
// Loaded before the UI's scripts.
"use strict";
(() => {
  const ROOT = new URL("./", document.currentScript.src).href;   // the bundle's root: backend.js sits there (lab/ loads ../backend.js)
  const realFetch = window.fetch.bind(window), RealWS = window.WebSocket;
  const snap = fetch(ROOT + "api.json").then(r => r.json());   // the UI's first calls wait for it
  const specs = {};   // lab id → labs/<id>.json (checks, solution steps)
  const spec = id => specs[id] || (specs[id] = realFetch(ROOT + `labs/${id}.json`).then(r => r.json()));
  const S = {vm: null, booting: null, running: null, jobs: {}, progress: null, bytes: {}, started: false};
  window.PYITE_BROWSER = S;
  // #2855: WebKit (Safari, and every browser on iOS) gets slower with every lab run in one page, until labs no
  // longer start. A fresh page is fast again, so there every lab after the first starts after a page reload:
  // the start request waits in sessionStorage over the reload, then runs (the image comes from the cache).
  const WEBKIT = /AppleWebKit/.test(navigator.userAgent) && !/Chrome|Chromium|Edg\//.test(navigator.userAgent);
  const RESUME = "pyite-browser-resume";
  // learner profiles live on the UI server: the preview has none, so the UI must not ask for a name
  try { localStorage.setItem("pyite-profile-asked", "1"); } catch { /* private mode */ }
  const getItem = Storage.prototype.getItem;
  Storage.prototype.getItem = function (k) { return k === "pyite-profile-asked" ? "1" : getItem.call(this, k); };

  // ------------------------------------------------------------------ the start-up progress line (Q2: option 1)
  const FIRST_MB = window.PYITE_FIRST_MB || 22;
  const bar = document.createElement("div");
  bar.id = "blProgress"; bar.hidden = true;
  bar.innerHTML = `<span class="bl-steps"></span><span class="bl-meter"><i></i></span><span class="bl-note"></span>`;
  const STEPS = ["Download", "Boot Linux", "Start the lab", "Ready"];
  function progress(step, note, frac) {
    S.progress = {step, note};
    bar.hidden = step === null;
    if (step === null) return;
    $q(".bl-steps").innerHTML = STEPS.map((s, i) => `<b class="${i < step ? "done" : i === step ? "now" : ""}">${s}</b>`).join(" → ");
    $q(".bl-note").textContent = note || "";
    $q(".bl-meter").hidden = frac === undefined;
    if (frac !== undefined) $q(".bl-meter i").style.width = Math.round(Math.min(1, frac) * 100) + "%";
  }
  const $q = s => bar.querySelector(s);
  document.addEventListener("DOMContentLoaded", () => {
    const banner = document.createElement("div");
    banner.id = "blBanner";
    banner.innerHTML = `<b>PREVIEW</b> This lab runs in your browser: a real Linux VM with real FRR routers, nothing to install.
      <a href="${ROOT}">All browser labs</a>`;
    document.body.prepend(banner);
    (document.querySelector("header") || document.body).after(bar);
    // Q1, option A: nothing downloads until the learner presses Start, and the button says how much
    const b = document.getElementById("btnStart");
    if (b) new MutationObserver(() => {
      const want = S.vm ? "▶ Start" : `▶ Start in your browser (~${FIRST_MB} MB)`;
      if (b.textContent === "Start" || (b.textContent !== want && b.textContent.startsWith("▶"))) b.textContent = want;
    }).observe(b, {childList: true, characterData: true, subtree: true});
  });

  // ------------------------------------------------------------------ the VM
  function boot() {
    if (S.booting) return S.booting;
    let loaded = 0;
    progress(0, "Getting the Linux image…", 0);
    const vm = new BrowserVM({base: ROOT, memMB: 512,
      onProgress: e => {
        if (e.stage === "download" && e.file) {
          S.bytes[e.file] = e.loaded;
          loaded = Object.values(S.bytes).reduce((a, b) => a + b, 0);
          progress(0, `${(loaded / 1e6).toFixed(1)} of about ${FIRST_MB} MB`, loaded / (FIRST_MB * 1e6));
        } else if (e.stage === "boot") progress(1, "Booting Linux…");
      },
      onTerm: (n, bytes) => { const t = TERMS[n]; if (t && t.ws) t.ws._recv(bytes); }});
    S.booting = vm.boot().then(() => { S.vm = vm; return vm; });
    S.booting.catch(e => { S.booting = null; progress(null); alert("The browser VM could not start: " + e.message); });
    return S.booting;
  }

  // the rest of the image, so the lab keeps working offline (sw.js)
  async function precache() {
    if (!navigator.serviceWorker || !navigator.serviceWorker.controller) return;
    const files = await realFetch(ROOT + "image/files.json").then(r => r.json()).catch(() => null);
    if (files) navigator.serviceWorker.controller.postMessage({precache: files.map(f => ROOT + "image/flat/" + f)});
  }

  const job = (id, action, work) => {
    S.jobs[id] = {action, state: "running", log: "", started: Date.now() / 1000};
    work().then(out => Object.assign(S.jobs[id], {state: "done", log: out || ""}),
      e => { Object.assign(S.jobs[id], {state: "error", log: String(e.message || e)}); progress(null); });
  };

  async function startLab(id, solved) {
    const vm = await boot();
    const sp = await spec(id);
    progress(2, `Starting ${(await snap)["/labs/" + id].nodes.map(n => n.id).join(", ")}…`);
    S.running = null;
    for (const n of [1, 2]) TERMS[n] && TERMS[n].ws && TERMS[n].ws._end();
    const lab = new BrowserLab(vm, sp);
    await lab.start();
    if (solved) await lab.solve();
    S.running = {id, lab}; S.started = true;
    progress(3, "The lab is running in this tab.");
    setTimeout(() => S.progress && S.progress.step === 3 && progress(null), 4000);
    precache();
    return "started in your browser";
  }

  // ------------------------------------------------------------------ /api
  const J = (obj, status = 200) => new Response(JSON.stringify(obj), {status, headers: {"Content-Type": "application/json"}});
  const live = id => S.running && S.running.id === id ? S.running.lab : null;
  const need = id => { const l = live(id); if (!l) throw Object.assign(new Error("start the lab first"), {status: 409}); return l; };

  async function api(method, path, q, body) {
    const sn = await snap;
    const parts = path.split("/").filter(Boolean);
    if (parts[0] !== "labs") {
      if (method === "GET" && path in sn) return sn[path];
      if (parts[0] === "profiles" && method === "GET") return [];
      if (parts[0] === "resources") return {pending: true};
      if (parts[0] === "host") return {running: S.running ? [S.running.id] : [], mem_free_mb: null, mem_total_mb: null, size: null};
      if (parts[0] === "packs") return [];
      if (parts[0] === "search") throw Object.assign(new Error("search is not part of the preview"), {status: 404});
      return {};
    }
    if (parts.length === 1) return sn["/labs"].map(l => ({...l, running: !!live(l.id)}));
    const id = parts[1], action = parts[2] || "", detail = sn["/labs/" + id];
    if (!detail) throw Object.assign(new Error("not in the preview: " + id), {status: 404});
    const running = !!live(id);
    if (method === "GET" && !action) return {...detail, running, topo_up: running, job: S.jobs[id] || null};
    if (method === "GET" && action === "job") return S.jobs[id] || {};
    if (method === "GET" && action === "ipam") return sn[`/labs/${id}/ipam`];
    if (method === "POST" && (action === "start" || action === "reset")) {
      if (Object.values(S.jobs).some(j => j.state === "running")) throw Object.assign(new Error("busy"), {status: 409});
      if (WEBKIT && S.started) {   // #2855: a clean page for every lab after the first
        try { sessionStorage.setItem(RESUME, JSON.stringify({id, action, solved: !!body.solved})); } catch { /* private mode: reuse the page */ }
        if (sessionStorage.getItem(RESUME)) {
          S.jobs[id] = {action, state: "running", log: "", started: Date.now() / 1000};
          progress(1, "Reloading the page for a clean start…"); setTimeout(() => location.reload(), 50);
          return {ok: true};
        }
      }
      job(id, action, () => startLab(id, !!body.solved));
      return {ok: true};
    }
    if (method === "POST" && action === "stop") {
      job(id, "stop", async () => {
        if (S.vm) await S.vm.run(". /usr/local/lib/pyite/lib.sh; lab_reset");
        S.running = null; return "stopped";
      });
      return {ok: true};
    }
    if (method === "POST" && action === "solve") {
      const r = await need(id).solve(body.task === undefined || body.task === null ? undefined : +body.task);
      return r.map(s => ({node: `task${s.task}/${s.file.split("/").pop()}`, rc: s.rc, out: s.out}));
    }
    if (method === "POST" && action === "check") {
      const res = await need(id).checks(0);
      return {results: res, progress: null};
    }
    if (method === "POST" && action === "exec") {
      const l = need(id), kind = detail.nodes.find(n => n.id === body.node).kind;
      const how = body.shell ? (kind === "frr" ? "sh" : "bash") : (kind === "frr" ? "vtysh" : "bash");
      const r = await S.vm.exec(body.node, how, body.cmd);
      return {rc: r.rc, out: r.out};
    }
    if (method === "GET" && action === "view") {
      need(id);
      const kind = detail.nodes.find(n => n.id === q.get("node")).kind, cmd = (sn._views[kind] || {})[q.get("name")] || "";
      const how = cmd.startsWith("sh:") || kind === "host" ? (kind === "frr" ? "sh" : "bash") : "vtysh";
      const r = await S.vm.exec(q.get("node"), how, cmd.replace(/^sh:/, ""));
      return {cmd, rc: r.rc, out: r.out};
    }
    if (action === "runs") return runs(method, id, detail, parts[3], parts[4], q, body);
    if (method === "GET" && action === "links") return running ? await linkStates(detail) : {};
    if (method === "GET" && action === "capture") return null;   // answered as a stream in fetch() below
    if (method === "GET" && ["switches", "peers", "addrs", "floods", "faults", "flows", "history", "tabs", "startup"].includes(action)) return action === "flows" ? [] : {};
    throw Object.assign(new Error(`${action} is not part of the browser preview`), {status: 404});
  }

  // test runs (labctl/pyite/runs.py): a command left running in a node, its output read as it grows
  const RUNS = {};
  let runSeq = 0;
  const pubRun = r => ({id: r.id, node: r.node, cmd: r.cmd, name: r.name, trace: r.trace, state: r.state, rc: r.rc,
    started: r.started, ended: r.ended, elapsed: Math.round(((r.ended || Date.now() / 1000) - r.started) * 10) / 10, size: r.size});
  async function refreshRun(r) {
    if (r.state !== "running") return;
    const x = await S.vm.run(`wc -c < /tmp/.run.${r.n} 2>/dev/null; cat /tmp/.run.${r.n}.rc 2>/dev/null`);
    const [size, rc] = x.out.trim().split("\n");
    r.size = +size || 0;
    if (rc !== undefined && rc !== "") Object.assign(r, {state: "done", rc: +rc, ended: Date.now() / 1000});
  }
  async function runs(method, id, detail, rid, sub, q, body) {
    if (method === "POST" && !rid) {
      need(id);
      const kind = (detail.nodes.find(n => n.id === body.node) || {}).kind;
      if (!kind) throw Object.assign(new Error(`lab ${id} has no node '${body.node}'`), {status: 400});
      const n = ++runSeq, how = kind === "frr" ? "sh" : "bash";
      const b64 = btoa(unescape(encodeURIComponent(body.cmd)));
      const x = await S.vm.run(`pyite-bg ${n} ${body.node} ${how} ${b64}`);
      const r = RUNS[`${id}.${n}`] = {id: `${id}.${n}`, n, lab: id, pid: x.out.trim(), node: body.node, cmd: body.cmd, name: body.name || "",
        trace: !!body.trace, state: "running", rc: null, started: Date.now() / 1000, ended: null, size: 0};
      return pubRun(r);
    }
    if (method === "GET" && !rid) {
      const mine = Object.values(RUNS).filter(r => r.lab === id).sort((a, b) => b.started - a.started);
      for (const r of mine) await refreshRun(r);
      return mine.map(pubRun);
    }
    const r = RUNS[decodeURIComponent(rid)];
    if (!r) throw Object.assign(new Error("no run " + rid), {status: 404});
    if (method === "POST" && sub === "stop") {
      await S.vm.run(`kill -TERM -- -${r.pid} 2>/dev/null; true`);
      if (r.state === "running") Object.assign(r, {state: "stopped", ended: Date.now() / 1000});
      return pubRun(r);
    }
    await refreshRun(r);
    const since = +(q.get("since") || 0);
    const x = await S.vm.run(`tail -c +${since + 1} /tmp/.run.${r.n} 2>/dev/null`);
    return {...pubRun(r), out: x.out, from: since, size: since + new TextEncoder().encode(x.out).length};
  }

  // packet counters of every link end, as core.link_states returns them (the UI's traffic overlay)
  async function linkStates(detail) {
    const nodes = [...new Set(detail.links.flatMap(l => [l.a, l.b]))];
    const r = await S.vm.run(nodes.map(n => `echo "@${n}"; nx ${n} ip -j -s link 2>/dev/null; echo`).join("; "));
    const per = {};
    for (const chunk of r.out.split("@").slice(1)) {
      const i = chunk.indexOf("\n"), n = chunk.slice(0, i);
      try { per[n] = Object.fromEntries(JSON.parse(chunk.slice(i + 1).trim()).map(x => [x.ifname, x])); } catch { per[n] = {}; }
    }
    const st = (n, f) => (per[n] || {})[f] || {};
    const out = {};
    for (const l of detail.links) {
      const a = st(l.a, l.a_if), b = st(l.b, l.b_if);
      out[l.id] = {a_state: a.operstate || "DOWN", b_state: b.operstate || "DOWN",
        a_tx: ((a.stats64 || {}).tx || {}).packets || 0, b_tx: ((b.stats64 || {}).tx || {}).packets || 0,
        up: a.operstate === "UP" && b.operstate === "UP"};
    }
    return out;
  }

  // a capture: tcpdump in the node, read as it grows, turned into the summary lines the capture panel reads
  // (tshark's "n  time  src → dst  PROTO  len  info"). Stops when the panel aborts the fetch.
  function capture(id, q, signal) {
    const node = q.get("node"), iface = q.get("iface"), filter = q.get("filter") || "", vm = S.vm;
    const f = `/tmp/.cap.${Math.random().toString(36).slice(2, 8)}`;
    const full = q.get("detail") === "full";
    let n = 0, off = 0, rest = "", t0 = null, timer = 0, pid = "";
    const stream = new ReadableStream({
      async start(ctl) {
        if (!live(id)) { ctl.enqueue(new TextEncoder().encode("Start the lab first.\n")); return ctl.close(); }
        const r = await vm.run(`nx ${vm.q(node)} sh -c ${vm.q(`exec tcpdump -l -n -e -tt ${full ? "-v" : ""} -i ${iface} ${filter}`)} > ${f} 2>&1 & echo $!`);
        pid = r.out.trim();
        const poll = async () => {
          if (signal && signal.aborted) return;
          const r2 = await vm.run(`tail -c +${off + 1} ${f} 2>/dev/null`).catch(() => ({out: ""}));
          off += new TextEncoder().encode(r2.out).length;
          const lines = (rest + r2.out).split("\n"); rest = lines.pop();
          const out = [];
          for (const ln of lines) {
            if (/^(tcpdump: |listening on |\d+ packets)/.test(ln)) continue;
            const m = /^(\d+\.\d+) (\S+) > (\S+), ethertype (\S+) \([^)]*\), length (\d+): (.*)$/.exec(ln);
            if (!m) { if (ln.trim()) out.push("    " + ln.trim()); continue; }
            if (t0 === null) t0 = +m[1];
            let [, ts, smac, dmac, et, len, info] = m, src = smac, dst = dmac, proto = et;
            const ip = /^(\d+\.\d+\.\d+\.\d+)(?:\.\d+)? > (\d+\.\d+\.\d+\.\d+)(?:\.\d+)?: (\S+)/.exec(info);
            if (ip) { src = ip[1]; dst = ip[2]; proto = ip[3].replace(/[:,]$/, "").toUpperCase(); }
            if (et === "802.1Q") { proto = "802.1Q"; }
            out.push(`${++n} ${(+ts - t0).toFixed(6)} ${src} → ${dst} ${proto} ${len} ${smac} → ${dmac} ${info}`);
          }
          if (out.length) ctl.enqueue(new TextEncoder().encode(out.join("\n") + "\n"));
          timer = setTimeout(poll, 700);
        };
        poll();
      },
      cancel() { stop(); },
    });
    const stop = () => { clearTimeout(timer); if (pid) vm.run(`kill ${pid} 2>/dev/null; rm -f ${f}`).catch(() => {}); pid = ""; };
    if (signal) signal.addEventListener("abort", stop);
    return new Response(stream, {headers: {"Content-Type": "text/plain; charset=utf-8"}});
  }

  // "Capture to .pcap": tcpdump -w in the node for the seconds asked, handed over as a file download
  async function pcapFile(id, q) {
    if (!live(id)) return J({error: "start the lab first"}, 409);
    const secs = Math.min(600, Math.max(1, +q.get("seconds") || 30)), filter = q.get("filter") || "";
    const r = await S.vm.run(`nx ${S.vm.q(q.get("node"))} timeout ${secs} tcpdump -U -w - -i ${S.vm.q(q.get("iface"))} ${filter} 2>/dev/null | base64 -w0`, (secs + 30) * 1000);
    const bin = Uint8Array.from(atob(r.out.trim()), c => c.charCodeAt(0));
    const name = `${id}_${q.get("node")}_${q.get("iface")}.pcap`;
    return new Response(bin, {headers: {"Content-Type": "application/vnd.tcpdump.pcap", "Content-Disposition": `attachment; filename="${name}"`}});
  }

  window.fetch = async (input, init = {}) => {
    const url = new URL(typeof input === "string" ? input : input.url, location.href);
    const i = url.pathname.indexOf("/api/");
    if (url.origin !== location.origin || i < 0) return realFetch(input, init);
    const path = url.pathname.slice(i + 4), method = (init.method || "GET").toUpperCase();
    let body = {};
    try { body = init.body ? JSON.parse(init.body) : {}; } catch { /* not JSON */ }
    if (method === "GET" && /^\/labs\/[^/]+\/capture$/.test(path)) {
      if (url.searchParams.get("format") === "pcap") return pcapFile(path.split("/")[2], url.searchParams);
      if (url.searchParams.get("detail") === "pdu") return J({error: "not part of the browser preview"}, 404);
      return capture(path.split("/")[2], url.searchParams, init.signal);
    }
    try { return J(await api(method, path, url.searchParams, body)); }
    catch (e) { return J({error: e.message}, e.status || 500); }
  };

  // ------------------------------------------------------------------ terminals: WebSocket → serial 1 or 2
  const TERMS = {1: null, 2: null};   // two terminals at a time; a third panel takes the one used longest ago
  let lastUse = 0;
  class FakeWS {
    constructor(url) {
      const u = new URL(url), node = u.searchParams.get("node"), mode = u.searchParams.get("mode") || "cli";
      this.readyState = 0; this.binaryType = "arraybuffer";
      this.onopen = this.onmessage = this.onclose = this.onerror = null;
      // a free serial, else the one used longest ago (its panel shows "session ended")
      let n = [1, 2].find(k => !TERMS[k]);
      if (!n) { n = [1, 2].sort((a, b) => TERMS[a].used - TERMS[b].used)[0]; TERMS[n].ws._end(); }
      this.n = n; TERMS[n] = {ws: this, used: ++lastUse};
      const cols = +u.searchParams.get("cols") || 100, rows = +u.searchParams.get("rows") || 30;
      setTimeout(async () => {
        if (!S.vm || !S.running) { this._end(); return; }
        await S.vm.termResize(n, cols, rows);
        await S.vm.termOpen(n, node, mode);
        this.readyState = 1; this.onopen && this.onopen({});
      }, 0);
    }
    send(d) {
      if (this.readyState !== 1) return;
      TERMS[this.n] && (TERMS[this.n].used = ++lastUse);
      if (typeof d === "string") {
        try { const j = JSON.parse(d); if (j.resize) { S.vm.termResize(this.n, j.resize[0], j.resize[1]); return; } } catch { /* text */ }
        S.vm.termSend(this.n, d);
      } else S.vm.termSend(this.n, new Uint8Array(d instanceof ArrayBuffer ? d : d.buffer));
    }
    _recv(bytes) { if (this.readyState === 1 && this.onmessage) this.onmessage({data: bytes.slice().buffer}); }
    _end() {
      if (this.readyState === 3) return;
      this.readyState = 3;
      if (TERMS[this.n] && TERMS[this.n].ws === this) TERMS[this.n] = null;
      this.onclose && this.onclose({});
    }
    close() { const n = this.n; this._end(); if (S.vm) S.vm.termClose(n).catch(() => {}); }
  }
  window.WebSocket = function (url, p) { return /\/api\/labs\/[^/]+\/term\b/.test(url) ? new FakeWS(url) : new RealWS(url, p); };
  Object.assign(window.WebSocket, {CONNECTING: 0, OPEN: 1, CLOSING: 2, CLOSED: 3});

  // the capture panel's "Capture to .pcap" navigates to the API URL, which no fetch() override sees:
  // take the click first, run the capture in the VM, and save the file from here
  document.addEventListener("click", async e => {
    const b = e.target.closest && e.target.closest(".capbar .pcap");
    if (!b) return;
    e.preventDefault(); e.stopImmediatePropagation();
    const panel = b.closest(".panel"), id = decodeURIComponent(location.hash.slice(1));
    const [node, iface] = panel.querySelector(".ep").value.split("|");
    const q = new URLSearchParams({node, iface, filter: panel.querySelector(".filter").value, seconds: panel.querySelector(".secs").value});
    b.disabled = true; const was = b.textContent; b.textContent = `capturing ${q.get("seconds")} s…`;
    try {
      const r = await pcapFile(id, q);
      if (!r.ok) throw new Error((await r.json()).error);
      const a = document.createElement("a");
      a.href = URL.createObjectURL(await r.blob()); a.download = `${id}_${node}_${iface}.pcap`; a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 10000);
    } catch (err) { alert(err.message); }
    b.disabled = false; b.textContent = was;
  }, true);

  // the start that reloaded the page (#2855) runs now
  let resume = null;
  try { resume = JSON.parse(sessionStorage.getItem(RESUME) || "null"); sessionStorage.removeItem(RESUME); } catch { /* none */ }
  if (resume && resume.id) job(resume.id, resume.action, () => startLab(resume.id, resume.solved));

  // ?autostart=1: press Start once the page is up (tests/README: checking the page in Safari by hand)
  if (new URLSearchParams(location.search).get("autostart"))
    addEventListener("load", () => setTimeout(() => { const b = document.getElementById("btnStart"); b && b.click(); }, 1500));

  if (navigator.serviceWorker) navigator.serviceWorker.register(ROOT + "sw.js", {scope: ROOT}).catch(() => {});
})();
