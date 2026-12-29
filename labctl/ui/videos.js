// =====================================================================================
// Lesson videos (videos.yaml, labctl/pyite/videos.py; user picks Dec 22): a "▶ Watch" button under each Part
// heading of a reading opens its video right there. Videos stream from the internet (videos.pyite.network)
// unless the lesson was downloaded into the VM, which plays them offline from /videos/<key>. With no internet
// and no download, the button stays, greyed, and says why. The Videos page (Labs ▸ Videos) lists every
// lesson's videos: download, remove, download all. Shares app.js's globals (lab, $, $$, api, post, esc).
// =====================================================================================
const VIDS = {data: null, online: null, checked: 0, poll: null};
const vmmss = s => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
const vsize = b => !b ? "0 MB" : b >= 1e9 ? `${(b / 1e9).toFixed(1)} GB` : `${Math.max(1, Math.round(b / 1e6))} MB`;
const VHOST = base => { try { return new URL(base).host; } catch { return "the internet"; } };

async function vidsLoad(force = false) {
  if (!VIDS.data || force) VIDS.data = await api("/videos").catch(() => ({base: "", lessons: {}, job: {}}));
  return VIDS.data;
}

// Without a click, PYITE asks no outside host for anything (#955): opening a lesson only asks the browser
// whether it's offline. Pressing Watch checks the video site for real, with one small request.
const vidsMaybeOnline = () => navigator.onLine !== false && VIDS.online !== false;

// Can this browser reach the video site? One small request, remembered for a minute (less when it failed).
async function vidsOnline(d) {
  const L = Object.values(d.lessons).find(l => l.parts.length);
  if (!d.base || !L) return false;
  const fresh = Date.now() - VIDS.checked < (VIDS.online ? 60000 : 15000);
  if (VIDS.online !== null && fresh) return VIDS.online;
  const ac = new AbortController(), t = setTimeout(() => ac.abort(), 5000);
  try {
    const p = L.parts[0], r = await fetch(`${d.base}/${p.subtitles ? p.subtitles.key : p.video.key}`, {method: "HEAD", mode: "cors", cache: "no-store", signal: ac.signal});
    VIDS.online = r.ok;
  } catch { VIDS.online = false; }
  clearTimeout(t); VIDS.checked = Date.now();
  return VIDS.online;
}

const vsrc = (d, f, here) => here ? `/videos/${f.key}` : `${d.base}/${f.key}`;

function vplayer(d, L, p) {
  const box = document.createElement("div"); box.className = "vplayer";
  const host = VHOST(d.base);
  box.innerHTML = `<video controls preload="metadata" ${p.local ? "" : 'crossorigin="anonymous"'}>
      <source src="${esc(vsrc(d, p.video, p.local))}" type="video/mp4">
      ${p.subtitles ? `<track kind="subtitles" srclang="en" label="English" src="${esc(vsrc(d, p.subtitles, p.local))}">` : ""}
    </video>
    <p class="vnote muted">Captions are in the picture; CC adds them as text too. ${p.local ? "Playing the copy downloaded to this computer."
      : `Streaming from <b>${esc(host)}</b>: this needs an internet connection. ${L.downloaded ? "" : `<a href="#" class="vdl">Download this lesson's videos (${vsize(L.bytes)})</a> to watch offline.`}`}</p>`;
  const dl = $(".vdl", box); if (dl) dl.onclick = e => { e.preventDefault(); vidsDownload([lab.id]); };
  $("video", box).addEventListener("error", () => { $(".vnote", box).innerHTML = `<b>The video didn't load.</b> ${p.local ? "" : `Check the internet connection (it streams from ${esc(host)}), or download the lesson's videos while you're online.`}`; }, true);
  return box;
}

// Stop a video card's player and free the stream.
function vstop(d) {
  const pl = $(".vplayer", d); if (!pl) return;
  const v = $("video", pl);
  if (v) { v.pause(); v.removeAttribute("src"); $$("source", v).forEach(x => x.remove()); v.load(); }
  pl.remove();
}

// The lesson's download line (under its title) and a collapsed video card under each Part heading that has
// a video (user, Dec 22; same as the website): "Narrated video of this Part · m:ss". Opening a card builds the
// player and plays; closing it stops and frees the stream; one card plays at a time. Offline and not
// downloaded: the card is greyed and opening it explains why.
async function lessonVideos(el) {
  if (typeof VIDEO_MODE !== "undefined" && VIDEO_MODE) return;   // recording a video: no video cards in it
  if (!lab || lab.type !== "reading") return;
  const d = await vidsLoad(), L = d.lessons[lab.id];
  const md = $(".panel.md", el);
  if (!L || !L.parts.length || !md) return;
  $$("details.vsection", md).forEach(x => { vstop(x); x.remove(); });
  $$(".vidbar", md).forEach(x => x.remove());
  const online = L.downloaded || vidsMaybeOnline();
  const bar = document.createElement("div"); bar.className = "vidbar";
  const h1 = $("h1", md); (h1 ? h1.after(bar) : md.prepend(bar));
  vidsBar(bar, d, L);
  const heads = wbHeads(md).filter(e => !PART_SKIP.test(e.textContent.trim()));   // wbfold.js sections
  for (const p of L.parts) {
    const h = heads[p.part - 1]; if (!h) continue;
    const ok = p.local || online;
    const card = document.createElement("details");
    card.className = "vsection" + (ok ? "" : " off");
    card.innerHTML = `<summary data-tip="${ok ? `Watch the video of this Part${p.local ? " (downloaded)" : ""}`
      : `Needs internet: videos stream from ${esc(VHOST(d.base))}. Download this lesson's videos to watch them offline.`}"
      ${ok ? "" : 'aria-disabled="true"'}><span class="vicon" aria-hidden="true">▶</span><span class="vkind">Video</span>
      <span class="vtitle">Narrated video of this Part${p.local ? ` <span class="vlocal">downloaded</span>` : ""}</span>
      <span class="vdur">${vmmss(p.seconds)}</span></summary>`;
    const hb = wbBodyOf(h); if (hb) hb.prepend(card); else h.after(card);   // in the section, so it folds with it
    $("summary", card).addEventListener("click", async e => {
      if (card.open) return;   // closing: the toggle handler stops the player
      e.preventDefault();
      if (!p.local && !(await vidsOnline(d))) {
        vtoast(`No internet: this video streams from ${VHOST(d.base)}. Download the lesson's videos while you're online to watch them offline.`);
        lessonVideos(el); return;   // grey the cards now that we know
      }
      $$("details.vsection[open]", md).forEach(x => { x.open = false; });
      card.open = true;
    });
    card.addEventListener("toggle", () => {
      if (!card.open) { vstop(card); return; }
      if ($(".vplayer", card)) return;
      const pl = vplayer(d, L, p); card.appendChild(pl); $("video", pl).play().catch(() => {});
    });
  }
}

function vidsBar(bar, d, L) {
  const job = d.job || {}, mine = job.state && (job.lessons || []).includes(lab.id);
  const n = L.parts.length, host = VHOST(d.base);
  if (mine && job.state === "running") {
    bar.innerHTML = `🎬 Downloading this lesson's videos… ${vsize(job.done)} of ${vsize(job.total)}`;
    vidsPoll(); return;
  }
  if (L.downloaded) {
    bar.innerHTML = `🎬 ${n} video${n === 1 ? "" : "s"} in this lesson · <b class="ok">✓ downloaded</b> (${vsize(L.bytes)}), they play without internet · <a href="#" class="vrm">Remove</a>`;
    $(".vrm", bar).onclick = e => { e.preventDefault(); vidsRemove([lab.id]); };
    return;
  }
  const failed = mine && job.state === "failed" ? `<span class="imperr">The last download stopped: ${esc(job.error || "unknown error")}.</span> ` : "";
  bar.innerHTML = `🎬 ${n} video${n === 1 ? "" : "s"} in this lesson, streamed from ${esc(host)}: <b>needs internet</b>. ${failed}<button class="vdl">⬇ Download for offline · ${vsize(L.bytes)}</button>`;
  $(".vdl", bar).onclick = () => vidsDownload([lab.id]);
}

async function vidsDownload(labs) {
  try { VIDS.data = await post("/videos/download", {lessons: labs}); }
  catch (e) { vtoast(`Couldn't start the download: ${e.message}`); return; }
  vidsRefresh(); vidsPoll();
}

async function vidsRemove(labs) {
  try { VIDS.data = await post("/videos/remove", {lessons: labs}); }
  catch (e) { vtoast(`Couldn't remove them: ${e.message}`); return; }
  vidsRefresh();
}

function vidsPoll() {
  if (VIDS.poll) return;
  VIDS.poll = setInterval(async () => {
    const d = await vidsLoad(true);
    if (!d.job || d.job.state !== "running") { clearInterval(VIDS.poll); VIDS.poll = null; }
    vidsRefresh();
  }, 1000);
}

// Redraw whatever shows video state: the open lesson's bar and buttons, and the Videos page.
function vidsRefresh() {
  const d = VIDS.data; if (!d) return;
  const bar = $(".vidbar"), L = lab && d.lessons[lab.id];
  if (bar && L) {
    const before = bar.dataset.k, k = `${L.downloaded}`;
    vidsBar(bar, d, L);
    if (before !== undefined && before !== k) { const wb = bar.closest(".panel.md"); if (wb) lessonVideos(wb.parentElement); }
    bar.dataset.k = k;
  }
  const page = $(".vidpage"); if (page) vidsPage(page);
}

function vtoast(msg) {   // a short note at the bottom of the window, gone after 7 s
  const t = document.createElement("div"); t.className = "vtoast"; t.setAttribute("role", "status"); t.textContent = msg;
  document.body.appendChild(t); setTimeout(() => t.remove(), 7000);
}

// Labs ▸ Videos: every lesson with videos, what's downloaded, and download all.
function videosDialog() {
  $("#drawer").classList.remove("open");
  const ov = document.createElement("div"); ov.className = "qover";
  ov.innerHTML = `<div class="quiz imp vidpage" role="dialog" aria-modal="true" aria-label="Lesson videos"></div>`;
  document.body.appendChild(ov);
  const close = () => { ov.remove(); document.removeEventListener("keydown", key); };
  const key = e => { if (e.key === "Escape") close(); };
  document.addEventListener("keydown", key);
  ov.onclick = e => { if (e.target === ov || e.target.closest(".qx")) close(); };
  vidsLoad(true).then(() => vidsPage($(".vidpage", ov)));
}

function vidsPage(box) {
  const d = VIDS.data || {lessons: {}}, ids = Object.keys(d.lessons), job = d.job || {};
  const total = ids.reduce((a, i) => a + d.lessons[i].bytes, 0), here = ids.reduce((a, i) => a + d.lessons[i].bytes_here, 0);
  const missing = ids.filter(i => !d.lessons[i].downloaded);
  const running = job.state === "running";
  box.innerHTML = `<div class="qhead"><b>Lesson videos</b><button class="icon qx" aria-label="Close" data-tip>✕</button></div>
    <p class="muted">Reading lessons have a video for each Part. They stream from <b>${esc(VHOST(d.base))}</b>, so watching
    them needs an internet connection. Download them to keep a copy on this computer (inside the PYITE VM) and
    watch without internet.</p>
    <p>Downloaded: <b>${vsize(here)}</b> of ${vsize(total)}${running ? ` · downloading… ${vsize(job.done)} of ${vsize(job.total)}` : ""}
    ${job.state === "failed" ? `<br><span class="imperr">The last download stopped: ${esc(job.error || "")}</span>` : ""}</p>
    ${ids.length ? `<table class="hops vidlist">${ids.map(i => { const L = d.lessons[i];
      return `<tr><td><a href="#${esc(i)}">${esc(KNOWN_LABS.get(i) || i)}</a> <span class="muted">${L.parts.length} video${L.parts.length === 1 ? "" : "s"}</span></td>
        <td class="muted">${vsize(L.bytes)}</td>
        <td>${L.downloaded ? `<b class="ok">✓</b> <button data-rm="${esc(i)}" ${running ? "disabled" : ""}>Remove</button>` : `<button data-dl="${esc(i)}" ${running ? "disabled" : ""}>⬇ Download</button>`}</td></tr>`; }).join("")}</table>`
      : `<p class="muted">No lesson videos yet.</p>`}
    <div class="qfoot"><span class="spacer"></span>${missing.length ? `<button class="primary vall" ${running ? "disabled" : ""}>⬇ Download all · ${vsize(total - here)}</button>` : ""}</div>`;
  $$("[data-dl]", box).forEach(b => b.onclick = () => vidsDownload([b.dataset.dl]));
  $$("[data-rm]", box).forEach(b => b.onclick = () => vidsRemove([b.dataset.rm]));
  $$(".vidlist a", box).forEach(a => a.onclick = () => box.closest(".qover").remove());
  const all = $(".vall", box); if (all) all.onclick = () => vidsDownload(missing);
}
