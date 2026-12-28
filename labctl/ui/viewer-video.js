// The big-lab viewer's video mode (?video=1): a narrated walk through one chapter of the lab's `video:`
// (lab.yaml, core.validate_video), recorded by scripts/dev/record-lab.mjs --viewer. The controls are hidden
// and the type is large; one flow at a time: a card with what you're watching, the Packet walk hop by hop
// (the map, the header change and the lookup large, the hop's `say:` as the caption, its `story:` line as
// a heading), then a card with what to watch for.
//
// URL: viewer.html?video=1&part=N#<lab>   chapter N of the lab's video (1-based); &flows=a,b instead of a chapter
//      &replay=1   answers come from window.PYITE_REPLAY (a saved real run: viewer.js RP), no lab needed
//      &fast=1     no narration or reading time (UI tests)
//      &capture=1  a quick pass against the running lab that keeps every answer (window.PYITE_CAPTURE)
// Narration: GET /api/labs/<id>/narration maps each spoken text to one clip (scripts/dev/narrate.py renders
// the flows' texts for a lab with `video:`). Events: the same "pyite-play" events as play.js (start, step,
// clip, caption, end, error), plus "chapter" with each flow's start, for the joined video's chapters.
"use strict";
(function () {
  const Q = new URLSearchParams(location.search);
  if (Q.get("video") !== "1") return;
  const CAPTURE = Q.get("capture") === "1", REPLAY = Q.get("replay") === "1";
  const FAST = CAPTURE || Q.get("fast") === "1";   // no narration or reading time (the capture, the UI tests)
  const PART = +Q.get("part") || 1;
  document.body.classList.add("video");
  const sleep = ms => new Promise(r => setTimeout(r, ms));
  const emit = (kind, detail = {}) => window.dispatchEvent(new CustomEvent("pyite-play", {detail: {kind, t: performance.now(), ...detail}}));
  const SENT_PAUSE = 12;   // as play.js: the pause after a sentence, in letters, to place captions in a clip
  const sentences = t => String(t || "").split(/(?<=[.!?]["')\]]*)\s+/).map(s => s.trim()).filter(Boolean);
  let clips = {}, started = false;

  // ---- the overlay: a card (intro, watch for), the story heading and the caption
  const ov = document.createElement("div");
  ov.id = "vVideo";
  ov.innerHTML = `<div class="vcard" hidden><div class="vk"></div><h1></h1><p></p></div>
    <div class="vbar"><div class="vstory" hidden></div><div class="vcap" aria-live="polite"></div></div>`;
  document.body.appendChild(ov);
  const card = $(".vcard", ov), storyEl = $(".vstory", ov), capEl = $(".vcap", ov);
  function caption(t) {
    t = String(t ?? "").replace(/`/g, "");
    if (t !== capEl.textContent) emit("caption", {text: t});
    capEl.textContent = t; capEl.hidden = !t;
  }
  function showCard(kicker, title, text) {
    $(".vk", card).textContent = kicker; $("h1", card).textContent = title; $("p", card).textContent = text || "";
    card.hidden = false; document.body.classList.add("vcarded");
  }
  function hideCard() { card.hidden = true; document.body.classList.remove("vcarded"); }
  function story(t) { storyEl.textContent = t || ""; storyEl.hidden = !t; }

  // ---- narration: one clip per text; captions follow it sentence by sentence (as play.js playClip)
  async function say(text, {cap = true} = {}) {
    text = String(text || "").trim();
    if (!text) return;
    const parts = sentences(text);
    if (FAST) { if (cap) caption(text); await sleep(150); return; }
    const c = clips[text];
    if (c && c.file && await playClip(c, parts, cap)) return;
    for (const s of parts) { if (cap) caption(s); await sleep(Math.max(1400, s.length * 1000 / 15)); }   // no clip: ~15 letters a second
  }
  function playClip(c, parts, cap) {
    return new Promise(done => {
      const a = new Audio(`/api/labs/${encodeURIComponent(LAB_ID)}/narration/${c.file}`);
      const weight = t => t.length + SENT_PAUSE, total = parts.reduce((n, t) => n + weight(t), 0) || 1;
      const starts = []; parts.reduce((n, t) => (starts.push(n / total), n + weight(t)), 0);
      let shown = -1;
      const at = () => { if (!a.duration || !cap) return; const f = a.currentTime / a.duration;
        let k = 0; while (k + 1 < parts.length && starts[k + 1] <= f) k++;
        if (k !== shown) { shown = k; caption(parts[k]); } };
      const tick = setInterval(at, 50);
      a.onended = () => { clearInterval(tick); done(true); };
      a.onerror = () => { clearInterval(tick); done(false); };
      a.onplay = () => { emit("clip", {file: c.file}); at(); };
      a.play().catch(() => { clearInterval(tick); done(false); });
    });
  }

  // ---- waiting on the viewer: the hop's lookups (runWhy) and its push/pop animation
  async function settle(max = 15000) {
    const t0 = Date.now();
    await sleep(200);
    while (Date.now() - t0 < max && (V.whyBusy || V.animating)) await sleep(150);
  }
  // the packet moving to the next hop, as viewer.js move() does, at a pace a viewer can follow
  function travel(ms) {
    return new Promise(done => {
      const t0 = performance.now();
      const step = now => {
        V.t = Math.min(1, (now - t0) / ms); drawPath();
        if (V.t < 1) requestAnimationFrame(step); else { V.t = 0; done(); }
      };
      requestAnimationFrame(step);
    });
  }
  // the flow's real packets: /flows says which links carry it, /packets gives its frames (viewer.js capture()).
  // A capture sends a flow that only runs when asked (traffic.cmd), and waits for one that runs now and then
  // (an SA message every 60 s) until it is seen.
  async function realPackets(f) {
    const send = CAPTURE && f.traffic && !f.traffic.running && f.traffic.cmd
      ? () => post(`/labs/${LAB_ID}/exec`, {node: f.from.node, cmd: f.traffic.cmd, shell: true}).catch(() => {}) : null;
    if (send) { send(); await sleep(2500); }
    for (let i = 0; i < (CAPTURE ? 40 : 1); i++) {
      if (send && i && i % 4 === 0) { send(); await sleep(2500); }   // a ping is over in seconds: send it again
      try { V.live = await api(`/labs/${LAB_ID}/flows`); } catch { V.live = null; }
      if (liveMatch()) break;
      if (CAPTURE) await sleep(2000);
    }
    await pollReal();
    V.snapAt = new Date();
    if (!liveMatch()) console.warn(`video: ${f.id} not seen on the wire`);
  }
  function chapterFlows() {
    const ids = Q.get("flows") ? Q.get("flows").split(",") : ((((V.lab.video || {}).chapters || [])[PART - 1]) || {}).flows || [];
    return ids.map(id => (V.lab.flows || []).find(f => f.id === id)).filter(Boolean);
  }
  // in video the lookup shows the hop's first output trimmed to what matters, the lines naming this
  // packet's addresses, label or prefix lit (decorated after every renderHop)
  const keysOf = () => {
    const f = V.flow, h = f.hops[V.hop], pk = V.packets[V.hop] || {};
    const text = [...(pk.arrived || []), ...(pk.left || [])].map(l => l.text).join(" ") + " " + (h.say || "") + " " + JSON.stringify(h.why || []);
    const ks = new Set([f.to.ip, f.from.ip].filter(Boolean).map(String));
    for (const m of text.match(/\b\d+\.\d+\.\d+\.\d+(?:\/\d+)?\b|\b1[6-9]\d{3}\b|\bfc00:[0-9a-f:]+\/\d+|\b2001:db8:[0-9a-f:]+/gi) || []) ks.add(m);
    return [...ks].filter(k => k.length > 3 && !/\.x$/.test(k));
  };
  const MAXL = 14;
  function decorate() {
    const H = $("#vHop"); if (!H || !V.flow) return;
    const ks = keysOf();
    // "eth → PoP" is where the frame went at the hop that last rewrote it: past that hop, just "eth" (the real MACs under it)
    $$(".lyr:not(.rewrite) .txt", H).forEach(t => { if (/^eth\s*→/.test(t.textContent)) t.textContent = "eth"; });
    // the packet as it arrived is the last hop's "left": shown only when this hop pops something from it
    const arr = $(".insp .col", H);
    if (arr && arr.id !== "vLeftCol") arr.classList.toggle("vsame", !!V.packets[V.hop] && !!V.packets[V.hop].arrived && !(V.packets[V.hop].arrived || []).some(l => l.op === "pop"));
    $$(".why pre", H).forEach(pre => {
      if (pre.dataset.v) return;
      // a generated lookup that doesn't apply here (a switch has no route): not worth a frame
      if (/^(RTNETLINK answers|could not run|\(no output\))/.test(pre.textContent.trim())) { pre.closest(".why").classList.add("vnone"); pre.dataset.v = "1"; return; }
      const lines = pre.textContent.split("\n");
      const hit = lines.map(l => ks.some(k => l.includes(k) || l.includes(k.replace(/\/\d+$/, ""))));
      let from = 0;
      const first = hit.indexOf(true);
      if (lines.length > MAXL && first > 2) from = Math.min(first - 2, lines.length - MAXL);
      const keep = lines.slice(from, from + MAXL);
      pre.innerHTML = (from ? `<span class="vmore">⋮</span>\n` : "") + keep.map((l, k) => hit[from + k] ? `<mark>${esc(l)}</mark>` : esc(l)).join("\n")
        + (from + MAXL < lines.length ? `\n<span class="vmore">⋮ ${lines.length - from - MAXL} more lines</span>` : "");
      pre.dataset.v = "1";
    });
  }
  const baseRender = renderHop;
  renderHop = function () { baseRender(); decorate(); };   // eslint-disable-line no-global-assign

  // the camera follows the packet: the hop before, this one and the next, never closer than a box's
  // worth of the map, so the router names stay readable and the path's direction shows
  function follow(i, ease = true) {
    const hs = V.flow.hops, items = [];
    for (let k = Math.max(0, i - 1); k <= Math.min(hs.length - 1, i + 1); k++) {
      const a = anchorOf(hs[k].at); items.push(a.group ? a.group.box : [...a.pt, 0, 0]);
    }
    let [x, y, w, h] = worldBounds(items);
    const W = 760, Hh = 470;   // the least of the map a view shows (world units)
    if (w < W) { x -= (W - w) / 2; w = W; }
    if (h < Hh) { y -= (Hh - h) / 2; h = Hh; }
    fitTo([x - 70, y - 70, w + 140, h + 140], ease);
  }
  async function run() {
    if (started) return; started = true;
    for (let i = 0; i < 200 && !(V.lab && V.startup); i++) await sleep(100);
    if (!V.startup || !V.startup.running) { emit("error", {text: "the lab isn't running (and no saved run was given)"}); return; }
    V.ready = true;
    const flows = chapterFlows();
    if (!flows.length) { emit("error", {text: `video: no flows in chapter ${PART}`}); return; }
    if (!FAST) { try { clips = (await (await fetch(`/api/labs/${encodeURIComponent(LAB_ID)}/narration`)).json()).clips || {}; } catch { clips = {}; } }
    const chapter = ((V.lab.video || {}).chapters || [])[PART - 1] || {};
    const steps = flows.reduce((n, f) => n + f.hops.length + 1, 0) + 1;   // per flow an intro and its hops; one watch-for card
    emit("start", {steps});
    let step = 0;
    const next = () => emit("step", {step: ++step});
    for (const [fi, f] of flows.entries()) {
      RP.ctx = f.id;
      selectFlow(f.id); stop();
      await realPackets(f);
      emit("chapter", {flow: f.id, title: f.title, seen: !!liveMatch()});
      // the intro card over the dimmed map, the path drawn
      drawMap(); fit(); renderHop();
      const kicker = flows.length > 1 ? `${chapter.title ? chapter.title + " · " : ""}part ${fi + 1} of ${flows.length}` : `${V.lab.title}`;
      showCard(kicker, f.title, f.about.watching);
      await say(f.about.watching);
      if (f.about.why) { $("p", card).textContent = f.about.why; await say(f.about.why); }
      caption(""); hideCard(); next();
      if (RP.missed.length) break;
      for (let i = 0; i < f.hops.length; i++) {
        if (i) { follow(i); await travel(FAST ? 50 : 1400); } else follow(0, false);
        goHop(i);
        await settle();
        const st = (f.story || []).find(s => s.hop - 1 === i);
        story(st ? st.say : "");
        if (st) await say(st.say, {cap: false});
        await say(f.hops[i].say);
        await sleep(FAST ? 50 : 600);
        caption("");   // the hop's last line ends with it, not under the next hop's heading
        next();
        if (RP.missed.length) break;
      }
      story(""); caption("");
      if (RP.missed.length) break;
    }
    // one "watch for" card ends the chapter: with several flows, each flow's in turn, under its own title
    if (!RP.missed.length) {
      showCard("Watch for", flows.length > 1 ? chapter.title || flows.map(f => f.title).join(" · ") : flows[0].title, flows.length > 1 ? "" : flows[0].about.watch_for);
      card.classList.toggle("multi", flows.length > 1);
      if (flows.length > 1) $("p", card).innerHTML = flows.map(f => `<span data-f="${esc(f.id)}"><b>${esc(f.title)}.</b> ${esc(f.about.watch_for)}</span>`).join("");
      for (const f of flows) {
        $$("p span", card).forEach(x => x.classList.toggle("on", x.dataset.f === f.id));
        await say(f.about.watch_for);
      }
      await sleep(FAST ? 50 : 1200);
      caption(""); hideCard(); card.classList.remove("multi"); next();
    }
    if (RP.missed.length) { emit("error", {text: `replay: no saved answer for ${RP.missed.slice(0, 3).join("; ")}`}); return; }
    emit("end");
  }
  window.pyiteVideo = {start: run, captured: () => RP.got};
})();
