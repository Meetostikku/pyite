// PYITE UI: a dockable workspace (Dockview) of panels around one running lab.
// Panels: workbook, topology, node:<n> (views + CLI/Shell tabs), cap:<link>, flows, tests, checks.
"use strict";
const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];
const css = v => getComputedStyle(document.documentElement).getPropertyValue(v).trim();
// a show card's video_text replaces its subtitle in Play's video mode (?video=1), where Live/Simulate buttons mean nothing
const VIDEO_MODE = new URLSearchParams(location.search).has("video");
const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
const store = {
  get: (k, d) => { try { return localStorage.getItem(k) ?? d; } catch { return d; } },
  set: (k, v) => { try { localStorage.setItem(k, v); } catch {} },
  del: k => { try { localStorage.removeItem(k); } catch {} },
};
const dark = () => NF_PREFS.isDark();
const S = () => NF_PREFS.scale;
const FLOW_COLORS = ["#e8590c", "#1c7ed6", "#2b8a3e", "#c2255c", "#7048e8", "#0c8599", "#e67700", "#5c940d"];
const TOP_LANES = 6;
const KIND_COLOR = k => css(k === "srl" ? "--srl" : k === "host" ? "--host" : "--frr");

let lab = null, cy = null, dv = null, pollTimer = null, topoEl = null;
let flowData = [], selectedFlow = null, addrMap = null, prevCounters = null;

async function api(path, opts = {}) {
  const r = await fetch("/api" + path, {headers: {"Content-Type": "application/json"}, ...opts});
  const j = await r.json();
  if (!r.ok) { const e = new Error(j.error || r.statusText); e.status = r.status; throw e; }
  return j;
}
const post = (p, body) => api(p, {method: "POST", body: JSON.stringify(body || {})});

// =====================================================================================
// Dockview workspace
// =====================================================================================
const DV = window["dockview-core"];
const components = {};   // name -> factory(params, element, panelApi) returning optional {dispose, resize}

function createDv() {
  const el = $("#dv");
  dv = DV.createDockview(el, {
    theme: dark() ? DV.themeDark : DV.themeLight,
    createComponent: ({id, name}) => {
      const element = document.createElement("div");
      element.style.height = "100%";
      let inst = null;
      return {
        element,
        init: params => {
          const p = params.params || {};
          if (lab && panelMissing({params: p})) { element.innerHTML = `<div class="empty">${esc(p.node || p.link)} is not in this lab.</div>`; return; }
          inst = components[name](p, element, params.api) || null;
        },
        layout: () => inst && inst.resize && inst.resize(),
        dispose: () => inst && inst.dispose && inst.dispose(),
      };
    },
    getTabContextMenuItems: () => ["float", "popout", "maximize", "close", "closeOthers"],
    createRightHeaderActionComponent: groupActions,
    popoutUrl: "/popout.html",
  });
  // dockview does not watch its container: re-layout whenever the window or header changes size
  const relayout = () => dv.layout(el.clientWidth, el.clientHeight, true);
  new ResizeObserver(relayout).observe(el);
  addEventListener("resize", relayout);
  dv.onDidLayoutChange(() => { if (lab && !restoring) store.set(LAYOUT_KEY + lab.id, JSON.stringify(dv.toJSON())); });
}
let restoring = false;

// Buttons at the right of every tab strip: float the group over the layout, or move it to its own window
// (for a second monitor). Popped-out windows close back into the layout.
function groupActions() {
  const element = document.createElement("div");
  element.className = "dv-actions";
  element.innerHTML = `<button aria-label="Float over the layout" data-tip>▭</button><button aria-label="Open in a new window (second monitor)" data-tip>⧉</button>`;
  return {
    element,
    init: ({group}) => {
      const [fl, po] = element.querySelectorAll("button");
      fl.onclick = () => { const p = group.activePanel; if (p) dv.addFloatingGroup(p, {width: 520, height: 380}); };
      po.onclick = () => dv.addPopoutGroup(group, {popoutUrl: "/popout.html"}).catch(e => alert("Could not open a window: " + e.message + "\nAllow pop-ups for this page."));
    },
    dispose: () => {},
  };
}

function panel(id) { return dv && dv.getPanel(id); }
function anchor(...ids) {
  for (const p of ids) {
    const hit = typeof p === "string" && p.endsWith("*") ? dv.panels.find(x => x.id.startsWith(p.slice(0, -1))) : panel(p);
    if (hit) return hit.id;
  }
  return null;
}
function openPanel(id, component, title, params, ...anchors) {
  const existing = panel(id);
  if (existing) { existing.api.setActive(); return existing; }
  const ref = anchor(...anchors);
  const position = ref ? {referencePanel: ref, direction: "within"}
    : panel("topology") ? {referencePanel: "topology", direction: "below"} : undefined;
  return dv.addPanel({id, component, title, params, position});
}
const LAYOUT_KEY = "nf-layout2-";   // bump to give everyone a new default layout
const WORK = ["node:*", "tests", "checks", "flows", "cap:*", "imp:*"];

// ---------------------------------------------------------------- layout presets
const PRESETS = {
  // Three areas: the workbook on the left (40%), the topology top right, and one tabbed group below it
  // for everything you work in: tests, checks, flows, terminals, captures.
  learn: {title: "Learn — workbook, topology, one work area", build() {
    const routers = lab.nodes.filter(n => n.kind !== "host").slice(0, 2);
    dv.addPanel({id: "workbook", component: "workbook", title: "Workbook"});
    dv.addPanel({id: "topology", component: "topology", title: "Topology", position: {referencePanel: "workbook", direction: "right"}});
    dv.addPanel({id: "tests", component: "tests", title: "Tests", position: {referencePanel: "topology", direction: "below"}});
    dv.addPanel({id: "checks", component: "checks", title: "Checks", position: {referencePanel: "tests", direction: "within"}});
    dv.addPanel({id: "flows", component: "flows", title: "Flows", position: {referencePanel: "tests", direction: "within"}});
    routers.forEach(n => dv.addPanel({id: `node:${n.id}`, component: "node", title: n.id, params: {node: n.id, view: "__cli"},
      position: {referencePanel: "tests", direction: "within"}}));
    sizeGroup("workbook", {width: Math.round(innerWidth * 0.4)});
    sizeGroup("topology", {height: Math.round((innerHeight - 48) * 0.5)});
    panel("tests").api.setActive();
  }},
  troubleshoot: {title: "Troubleshoot — topology, captures, flows", build() {
    dv.addPanel({id: "topology", component: "topology", title: "Topology"});
    dv.addPanel({id: "flows", component: "flows", title: "Flows", position: {referencePanel: "topology", direction: "right"}});
    dv.addPanel({id: "workbook", component: "workbook", title: "Workbook", position: {referencePanel: "flows", direction: "within"}});
    dv.addPanel({id: "checks", component: "checks", title: "Checks", position: {referencePanel: "topology", direction: "below"}});
    dv.addPanel({id: "tests", component: "tests", title: "Tests", position: {referencePanel: "checks", direction: "within"}});
    sizeGroup("flows", {width: Math.round(innerWidth * 0.33)});
    sizeGroup("topology", {height: Math.round((innerHeight - 48) * 0.58)});
    panel("flows").api.setActive(); panel("checks").api.setActive();
  }},
  // reading lessons (00-start-here): the workbook alone, full width; not offered in the Layout menu
  read: {title: "Read", hidden: true, build() {
    dv.addPanel({id: "workbook", component: "workbook", title: "Lesson"});
  }},
  focus: {title: "Focus — topology and one terminal", build() {
    const r = lab.nodes.find(n => n.kind !== "host") || lab.nodes[0];
    dv.addPanel({id: "topology", component: "topology", title: "Topology"});
    dv.addPanel({id: `node:${r.id}`, component: "node", title: r.id, params: {node: r.id, view: "__cli"},
      position: {referencePanel: "topology", direction: "right"}});
    dv.addPanel({id: "workbook", component: "workbook", title: "Workbook", position: {referencePanel: `node:${r.id}`, direction: "within"}});
    panel(`node:${r.id}`).api.setActive();
    sizeGroup("topology", {width: Math.round(innerWidth * 0.5)});
  }},
};
function sizeGroup(id, size) { try { panel(id).group.api.setSize(size); } catch {} }
function applyPreset(name) {
  restoring = true;
  dv.clear();
  PRESETS[name].build();
  restoring = false;
  store.set(LAYOUT_KEY + lab.id, JSON.stringify(dv.toJSON()));
}
// Windows can only be opened from a click, so a saved pop-out window comes back as a floating panel.
function unpopout(layout) {
  const pops = layout.popoutGroups || [];
  layout.floatingGroups = [...(layout.floatingGroups || []), ...pops.map((p, i) => ({data: p.data,
    position: {left: 60 + i * 30, top: 60 + i * 30, width: (p.position && p.position.width) || 520, height: (p.position && p.position.height) || 380}}))];
  delete layout.popoutGroups;
  return layout;
}
function restoreLayout() {
  if (lab.type === "reading") return applyPreset("read");
  const saved = store.get(LAYOUT_KEY + lab.id);
  restoring = true;
  dv.clear();
  let ok = false;
  if (saved) { try { dv.fromJSON(unpopout(JSON.parse(saved))); ok = dv.panels.length > 0; } catch (e) { console.warn("layout restore failed", e); dv.clear(); } }
  restoring = false;
  if (!ok) applyPreset("learn");
}

// ---------------------------------------------------------------- menus
function menu(x, y, items, doc = document) {
  closeMenu();
  const W = doc.defaultView || window;
  if (!menuWindows.has(W)) {   // pop-out windows need their own close handlers
    menuWindows.add(W);
    W.addEventListener("mousedown", e => { if (!e.target.closest("#ctxmenu")) closeMenu(); });
    W.addEventListener("keydown", e => e.key === "Escape" && closeMenu());
  }
  const m = doc.createElement("div");
  m.className = "menu"; m.id = "ctxmenu";
  m.innerHTML = items.map((it, i) => it === "-" ? '<div class="sep"></div>' : it.hdr ? `<div class="hdr">${esc(it.hdr)}</div>`
    : `<div class="item" data-i="${i}">${esc(it.label)}</div>`).join("");
  doc.body.appendChild(m);
  openMenu = m;
  m.style.left = Math.min(x, W.innerWidth - m.offsetWidth - 8) + "px";
  m.style.top = Math.min(y, W.innerHeight - m.offsetHeight - 8) + "px";
  m.onclick = e => { const i = e.target.dataset.i; if (i !== undefined) { closeMenu(); items[+i].fn(); } };
}
let openMenu = null;
const menuWindows = new WeakSet();
function closeMenu() { if (openMenu) { openMenu.remove(); openMenu = null; } }

$("#btnLayout").onclick = e => {
  const r = e.target.getBoundingClientRect();
  if (!lab) return;
  const mine = userLayouts();
  menu(r.left, r.bottom + 4, [
    {hdr: "Presets"},
    ...Object.entries(PRESETS).filter(([, p]) => !p.hidden).map(([k, p]) => ({label: p.title, fn: () => applyPreset(k)})),
    "-", {hdr: "Your layouts"},
    ...(Object.keys(mine).length ? Object.keys(mine).sort().map(n => ({label: n, fn: () => applyUserLayout(n)}))
      : [{hdr: "none yet: arrange the panels, then save"}]),
    "-",
    {label: "Save current layout as…", fn: () => nameDialog(r.left, r.bottom + 4, "Save layout as", "", saveUserLayout)},
    ...(Object.keys(mine).length ? [{label: "Delete a saved layout…", fn: () => menu(r.left, r.bottom + 4, [
      {hdr: "Delete which layout?"}, ...Object.keys(mine).sort().map(n => ({label: `✕  ${n}`, fn: () => deleteUserLayout(n)}))])}] : []),
    {label: "Reset to default (Learn)", fn: () => { store.del(LAYOUT_KEY + lab.id); applyPreset("learn"); }},
  ]);
};

// ---------------------------------------------------------------- user layouts
// Saved in the browser and offered in every lab. Panels for nodes or links a lab does not have are dropped
// when the layout is applied there.
const userLayouts = () => { try { return JSON.parse(store.get("nf-user-layouts", "{}")) || {}; } catch { return {}; } };
function saveUserLayout(name) {
  name = name.trim().slice(0, 40);
  if (!name) return;
  const all = userLayouts();
  all[name] = {layout: dv.toJSON(), saved: Date.now(), from: lab.id};
  store.set("nf-user-layouts", JSON.stringify(all));
}
function deleteUserLayout(name) {
  const all = userLayouts(); delete all[name];
  store.set("nf-user-layouts", JSON.stringify(all));
}
const panelMissing = p => {
  const params = p.params || {};
  if (params.node && !lab.nodes.some(n => n.id === params.node)) return true;
  if (params.link && !capLink(params.link)) return true;   // a link, or a node's radio (ADR-0018)
  return false;
};
function applyUserLayout(name) {
  const saved = userLayouts()[name];
  if (!saved) return;
  restoring = true;
  dv.clear();
  try {
    dv.fromJSON(unpopout(JSON.parse(JSON.stringify(saved.layout))));
    dv.panels.filter(panelMissing).forEach(p => dv.removePanel(p));
  } catch (e) { console.warn("layout failed", e); dv.clear(); }
  restoring = false;
  if (!dv.panels.length) return applyPreset("learn");
  store.set(LAYOUT_KEY + lab.id, JSON.stringify(dv.toJSON()));
}
// a small inline name prompt (window.prompt is blocked in some embedded browsers)
function nameDialog(x, y, title, value, done, placeholder = "e.g. Two monitors, Capture focus", button = "Save") {
  closeMenu();
  const m = document.createElement("div");
  m.className = "menu"; m.id = "ctxmenu";
  m.innerHTML = `<div class="hdr">${esc(title)}</div><div class="row" style="margin:4px 8px 6px">
    <input class="nm" maxlength="40" placeholder="${esc(placeholder)}" style="flex:1" value="${esc(value)}"><button class="primary ok">${esc(button)}</button></div>`;
  document.body.appendChild(m);
  openMenu = m;
  m.style.left = Math.min(x, innerWidth - m.offsetWidth - 8) + "px"; m.style.top = y + "px";
  const inp = $(".nm", m), ok = () => { const v = inp.value; closeMenu(); done(v); };
  $(".ok", m).onclick = ok;
  inp.onkeydown = e => { if (e.key === "Enter") ok(); };
  inp.focus(); inp.select();
}
$("#btnPanels").onclick = e => {
  const r = e.target.getBoundingClientRect();
  if (!lab) return;
  menu(r.left, r.bottom + 4, [
    {label: "Workbook", fn: () => openPanel("workbook", "workbook", "Workbook", {}, "topology")},
    {label: "Topology", fn: () => openPanel("topology", "topology", "Topology", {}, "workbook")},
    {label: "Flows", fn: () => openPanel("flows", "flows", "Flows", {}, ...WORK)},
    {label: "Tests", fn: () => openPanel("tests", "tests", "Tests", {}, ...WORK)},
    {label: "Checks", fn: () => openPanel("checks", "checks", "Checks", {}, ...WORK)},
    {label: "IPAM — allocated prefixes", fn: () => openPanel("ipam", "ipam", "IPAM", {}, ...WORK)},
    {label: "Help — the user guide", fn: openHelp},
    // not for a troubleshooting lab: its lab.yaml can hold the faults, so no builder and no export (#297)
    ...(lab.troubleshooting ? [] : ["-", {label: "Edit in lab builder", fn: () => location.href = `builder.html#${lab.id}`},
      {label: lab.series ? "Export this series (share as a file)" : "Export this lab (share as a file)", fn: () => location.href = `/api/labs/${lab.id}/export`}]),
    "-", {hdr: "Node pages and terminals"},
    ...lab.nodes.map(n => ({label: `${n.id} — node window`, fn: () => openNode(n.id, lab.running ? "__cli" : null)})),
  ]);
};

// Right-click a link: capture on it, or pull / reconnect its "cable" for failure drills.
function linkMenu(x, y, edge, doc = document) {
  const l = lab.links.find(v => `${v.a}:${v.a_if}--${v.b}:${v.b_if}` === edge.id());
  if (!l) return;
  const isDown = edge.hasClass("down");
  const setLink = async up => {
    if (!lab.running) return alert("Start the lab first.");
    try {
      await post(`/labs/${lab.id}/link`, {link: edge.id(), up});
      const ls = await api(`/labs/${lab.id}/links`).catch(() => null); if (ls && cy) applyLinkStates(ls);
    } catch (e) { alert(e.message); }
  };
  menu(x, y, [
    {hdr: `${l.a}:${l.a_if}  ↔  ${l.b}:${l.b_if}`},
    {label: "Capture on this link", fn: () => openCapture(edge.id())},
    "-",
    // delay, loss, rate… (#810); not in a troubleshooting lab, where it could hide or mimic the fault
    ...(lab.troubleshooting ? [] : [{label: "Impair this link (delay, loss, rate…)", fn: () => openImpair(edge.id())}]),
    isDown ? {label: "Bring link up (reconnect)", fn: () => setLink(true)}
           : {label: "Take link down (pull the cable)", fn: () => setLink(false)},
  ], doc);
}

function nodeMenu(x, y, id, doc = document) {
  const n = lab.nodes.find(v => v.id === id);
  const ifs = lab.links.filter(l => l.a === id || l.b === id)
    .map(l => ({l, ifc: l.a === id ? l.a_if : l.b_if, peer: l.a === id ? `${l.b}:${l.b_if}` : `${l.a}:${l.a_if}`}));
  menu(x, y, [
    {hdr: `${id} · ${n.kind}`},
    {label: "Node window", fn: () => openNode(id)},
    {label: n.kind === "host" ? "Terminal (bash)" : `CLI (${n.kind === "srl" ? "sr_cli" : "vtysh"})`, fn: () => openTerm(id, "cli")},
    ...(n.kind !== "host" ? [{label: "Linux shell", fn: () => openTerm(id, "shell")}] : []),
    {label: "Flows through this node", fn: () => openNode(id, "__flows")},
    ...webPages(id).map(w => ({label: `${w.label} ↗ (web page, new tab)`, fn: () => openWeb(w)})),
    "-", {hdr: "Capture on"},
    ...ifs.map(({l, ifc, peer}) => ({label: `${ifc}  →  ${peer}`, fn: () => openCapture(l.id, id)})),
    ...nodeRadios(id).map(ifc => ({label: `${ifc}  (Wi-Fi radio)`, fn: () => openCapture(`${RADIO}${id}:${ifc}`, id)})),
  ], doc);
}

// =====================================================================================
// Header, lab drawer, node strip, lab lifecycle
// =====================================================================================
$("#btnLabs").onclick = e => { e.stopPropagation(); $("#drawer").classList.toggle("open"); };
document.addEventListener("click", e => { if (!e.composedPath().includes($("#drawer")) && e.target.id !== "btnLabs") $("#drawer").classList.remove("open"); });

// The Labs drawer: modules and series fold. The module and series of the open lab start unfolded;
// anything the user folds or unfolds is remembered. Typing in the filter shows matching labs only.
const NAV_KEY = "nf.navFold";
let navFold = {};   // "a:<area>" / "m:<module>" / "s:<series>" -> true (open) | false (closed), set by the user
try { navFold = JSON.parse(localStorage.getItem(NAV_KEY) || "{}"); } catch {}
let navFilter = "";
function navShell() {
  if ($("#navlist")) return;
  $("#drawer").innerHTML = `<a href="#" class="home"><b>⌂ Home</b><small>your progress and what's next</small></a>
    <a href="builder.html"><b>+ New lab</b><small>draw a topology in the lab builder</small></a>
    <a href="#" class="import"><b>⇪ Import labs</b><small>add labs someone shared with you, or manage your packs</small></a>
    <a href="#" class="videos"><b>▶ Videos</b><small>lesson videos: watch online, or download them for offline</small></a>
    <input id="navq" type="search" placeholder="Filter labs…" autocomplete="off" spellcheck="false"><div id="navlist"></div>
    <a href="#" id="navsearch" hidden title="Search every workbook Part, the glossary and the labs (Ctrl+K)">🔍 <span class="n"></span> “<span class="q"></span>” <kbd>⏎</kbd></a>`;
  $("#drawer a.import").onclick = e => { e.preventDefault(); importDialog(); };
  $("#drawer a.videos").onclick = e => { e.preventDefault(); videosDialog(); };
  $("#navq").oninput = e => { navFilter = e.target.value.trim().toLowerCase(); renderNav(); searchDrawerLine(e.target.value.trim()); };
  // full-text search (search.js): Enter in the filter, or the line under the labs, opens it with these words
  const toSearch = () => { const q = $("#navq").value.trim(); $("#drawer").classList.remove("open"); searchDialog(q); };
  $("#navq").onkeydown = e => { if (e.key === "Enter" && $("#navq").value.trim()) { e.preventDefault(); toSearch(); } };
  $("#navq").onfocus = () => searchWarm();
  $("#navsearch").onclick = e => { e.preventDefault(); e.stopPropagation(); toSearch(); };
  $("#navlist").addEventListener("click", e => {
    const f = e.target.closest("[data-k]");
    if (!f || e.target.closest("a")) return;
    e.stopPropagation();   // the re-render detaches the target, and the outside-click handler would close the drawer
    const k = f.dataset.k, opening = !f.classList.contains("open");
    navFold[k] = opening;
    try { localStorage.setItem(NAV_KEY, JSON.stringify(navFold)); } catch {}
    renderNav();
    if (opening) revealFold(k);
  });
  $("#navlist").addEventListener("keydown", e => { if ((e.key === "Enter" || e.key === " ") && e.target.dataset.k) { e.preventDefault(); e.target.click(); } });
}
// Lab versions (MACHINE_SIZES decision 7): Mixed lists the SR Linux labs, FRR only lists their FRR versions
// (and hides SR Linux labs that have none). Kept per profile; an install without SR Linux is always FRR only.
let ALL_LABS = [], INSTALL = {kinds_off: []}, VARIANT = new Map();
const labMode = () => (INSTALL.kinds_off || []).includes("srl") ? "frr" : (PROFILE && PROFILE.lab_mode) || NF_PREFS.labMode;
const pkey = id => VARIANT.get(id) || id;   // an FRR version keeps its progress under the original's id
function visibleInMode(l) {
  if (labMode() === "frr") return !l.needs_srl;
  return !(l.variant_of && ALL_LABS.some(o => o.id === l.variant_of));
}
function counterpart(id) {   // the version of this lab the current mode lists, if it hides this one
  const l = ALL_LABS.find(x => x.id === id);
  if (!l || visibleInMode(l)) return null;
  const alt = l.variant_of || l.frr_version;
  return alt && ALL_LABS.some(x => x.id === alt && visibleInMode(x)) ? alt : null;
}
NF_PREFS.labModeHook = async m => {
  if (PROFILE) { try { PROFILE.lab_mode = (await post("/profiles/" + PROFILE.id, {lab_mode: m})).lab_mode; } catch (e) { alert(e.message); } }
  await loadNav();
  const cur = location.hash.slice(1), alt = cur && counterpart(cur);
  if (alt) location.replace("#" + alt);
};
async function loadNav() {
  const labs = await api("/labs");
  if (!loadNav.install) { loadNav.install = true; INSTALL = await api("/install").catch(() => INSTALL);
    const srlOff = (INSTALL.kinds_off || []).includes("srl");
    NF_PREFS.labModeLock = srlOff ? `SR Linux isn't installed. ${INSTALL.srl_back || ""}` : "";
    NF_PREFS.labModeCmd = srlOff ? INSTALL.srl_cmd || "" : ""; }
  ALL_LABS = labs;
  VARIANT = new Map(labs.filter(l => l.variant_of).map(l => [l.id, l.variant_of]));
  LABS = labs.filter(visibleInMode);
  if (!Object.keys(CHECKINS).length) CHECKINS = await api("/checkins").catch(() => ({}));
  if (!AREAS.length) AREAS = await api("/areas").catch(() => []);
  KNOWN_LABS = new Map(labs.map(l => [l.id, l.title]));
  renderNav(); sizePill();
  if (homeShown()) renderHome();
  return labs;
}
// What kind of lab this is, as one icon in a fixed-width column (Labs drawer, home dashboard, check-in review list); the
// kind comes from the lab's own fields: type, troubleshooting, and the module's track ("big": 19-big-labs).
const LAB_KINDS = {reading: ["📖", "Reading lesson"], tshoot: ["🚨", "Troubleshooting lab"], big: ["🏗", "Big lab"], lab: ["🔧", "Hands-on lab"]};
const labKind = l => l.type === "reading" ? "reading" : l.troubleshooting ? "tshoot" : l.track === "big" ? "big" : "lab";
const kindIcon = l => { if (!l) return ""; const [icon, what] = LAB_KINDS[labKind(l)]; return `<span class="lk" role="img" aria-label="${what}" data-tip>${icon}</span>`; };
function renderNav() {
  navShell();
  const labs = LABS || [], q = navFilter, cur = lab && !homeShown() ? lab.id : null;
  $("#drawer a.home").classList.toggle("active", homeShown());
  const match = (l, mod) => !q || [l.title, l.id, mod, l.module_title, l.series && l.series.title].some(x => x && x.toLowerCase().includes(q));
  const isOpen = (k, here) => q ? true : k in navFold ? navFold[k] : here;
  const fold = (k, open, cls, inner) => `<div class="${cls} fold${open ? " open" : ""}" data-k="${esc(k)}" role="button" tabindex="0" aria-expanded="${open}"><span class="caret">${open ? "▾" : "▸"}</span>${inner}</div>`;
  let html = "";
  const groups = areaGroups(modules(labs));
  // Subjects (labs/areas.yaml) fold like modules: before the learner picks, only the open lab's subject is
  // expanded (on Home, the first one). Folded, a subject shows its running dot, progress and total time.
  const curArea = (LABS || []).find(l => l.id === cur)?.area || (groups[0] && groups[0].area.id);
  for (const {area, mods} of groups) {
    if (groups.length > 1) {
      if (!mods.some(([mod, all]) => all.some(l => match(l, mod)))) continue;
      const every = mods.flatMap(([, all]) => all), ak = "a:" + area.id, aOpen = isOpen(ak, area.id === curArea);
      const adone = every.filter(l => labStatus(l).k === "done").length;
      const arun = !aOpen && every.some(l => l.running) ? '<span class="dot"></span>' : "";
      html += fold(ak, aOpen, `darea${area.color ? " tinted" : ""}`, `<span class="atitle">${esc(area.title)}</span>${arun}${PROFILE ? `<span class="cnt">${adone}/${every.length}</span>` : ""}<span class="dur">${fmtDur(mins(every))}</span>`).replace('class="darea', `style="${areaStyle(area)}" class="darea`);
      if (!aOpen) continue;
    }
    for (const [mod, all] of mods) {
      const ls = all.filter(l => match(l, mod));
      if (!ls.length) continue;
      const done = all.filter(l => labStatus(l).k === "done").length, mk = "m:" + mod;
      const mOpen = isOpen(mk, all.some(l => l.id === cur));
      const running = !mOpen && all.some(l => l.running) ? '<span class="dot"></span>' : "";
      html += fold(mk, mOpen, "dmod", `<h3>${esc(modName(mod, all))}${running}${PROFILE ? `<span class="cnt">${done}/${all.length}</span>` : ""}<span class="dur">${fmtDur(mins(all))}</span></h3>`);
      if (!mOpen) continue;
      // lab_sequence (module.yaml): a module in strict order numbers its labs and says so; else "Any order"
      const strict = all[0].lab_sequence !== false, ord = new Map();
      seriesRows(all).forEach((r, i) => ord.set(r.lab ? r.lab.id : "s:" + r.series.id, i + 1));
      html += `<div class="dseq">${strict ? "Do these in order" : "Any order"}</div>`;
      const num = key => strict ? `<span class="ord">${ord.get(key)}</span>` : "";
      const item = (l, n) => { const st = labStatus(l);
        return `<a href="#${l.id}" data-id="${l.id}" class="${n ? "inser " : ""}${notInstalled(l) ? "ni " : ""}${l.id === cur ? "active" : ""}">${PROFILE ? `<span class="mk ${st.k}" title="${esc(st.text || "not started")}">${st.mark}</span>` : ""}${n ? `<span class="step">${n}</span>` : num(l.id)}${kindIcon(l)}${esc(l.title)}${niChip(l)}${sizeBadge(l)}${l.running ? '<span class="dot"></span>' : ""}<small>${esc(l.id)} · ${l.type === "reading" ? "reading" : esc(l.level)}${l.duration ? " · " + l.duration + "m" : ""}${PROFILE && st.text ? " · " + esc(st.text) : ""}</small></a>`; };
      for (const r of seriesRows(ls)) {
        if (r.lab) { html += item(r.lab); continue; }
        const s = r.series, full = all.filter(l => l.series && l.series.id === s.id), sk = "s:" + s.id;
        const sOpen = isOpen(sk, full.some(l => l.id === cur));
        const sdone = full.filter(l => labStatus(l).k === "done").length;
        const srun = !sOpen && full.some(l => l.running) ? '<span class="dot"></span>' : "";
        html += fold(sk, sOpen, "dser", `${num("s:" + s.id)}<b title="A series: short labs on one topology, each starting where the last ended">${esc(s.title)}</b>${srun}<span class="dots">${seriesDots({...s, labs: full})}</span><span class="dur">${fmtDur(mins(full))}</span>${PROFILE ? `<span class="cnt">${sdone}/${full.length}</span>` : ""}`);
        if (sOpen) s.labs.forEach(l => html += item(l, full.indexOf(l) + 1));
      }
    }
  }
  $("#navlist").innerHTML = html || `<p class="muted navnone">No labs match “${esc(q)}”.</p>`;
}
// After a subject, module or series unfolds, scroll the drawer so its contents show: down far enough for
// the last row it opened, but never so far that its own heading leaves the top.
const FOLD_LEVEL = el => el.classList.contains("darea") ? 0 : el.classList.contains("dmod") ? 1 : el.classList.contains("dser") ? 2 : 3;
function revealFold(k) {
  const box = $("#drawer"), head = $$("#navlist .fold").find(x => x.dataset.k === k);
  if (!box || !head) return;
  let last = head;
  for (let n = head.nextElementSibling; n && FOLD_LEVEL(n) > FOLD_LEVEL(head); n = n.nextElementSibling) last = n;
  const top = box.getBoundingClientRect().top, view = box.clientHeight;
  const headTop = head.getBoundingClientRect().top - top, lastBottom = last.getBoundingClientRect().bottom - top;
  const by = Math.min(lastBottom - view, headTop);   // show the end, keep the heading in view
  if (by > 0) box.scrollBy({top: by, behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth"});
}
function seriesRows(ls) {
  const rows = [], byId = new Map();
  for (const l of ls) {
    if (!l.series) { rows.push({lab: l}); continue; }
    if (!byId.has(l.series.id)) { const r = {series: {id: l.series.id, title: l.series.title, labs: []}}; byId.set(l.series.id, r); rows.push(r); }
    byId.get(l.series.id).series.labs.push(l);
  }
  return rows;
}
const DOT = {done: "●", skip: "⤼", part: "◐", seen: "◌", todo: "○"};
const finished = l => ["done", "skip"].includes(labStatus(l).k);
const mins = ls => ls.reduce((a, l) => a + (+l.duration || 0), 0);
// ---------------------------------------------------------------- machine sizes (docs/MACHINE_SIZES.md)
// Each lab's size is computed by the server from its nodes; the badge shows only above S, and turns
// amber when the lab is bigger than this VM. Start always works: it may fit anyway.
const SIZES = ["S", "M", "L", "XL", "XXL"], SIZE_GB = {S: 8, M: 16, L: 24, XL: 48, XXL: 64};
let VM_SIZE = null;
const tooBig = l => !!(l && l.size && VM_SIZE && SIZES.indexOf(l.size) > SIZES.indexOf(VM_SIZE));
const sizeTitle = l => `Size ${l.size}: its nodes need about ${fmtMB(l.need_mb)}, so it wants an ${l.size} VM (${SIZE_GB[l.size]} GB)`
  + (VM_SIZE ? `. This VM is ${VM_SIZE}${tooBig(l) ? ": it may not fit, but you can still start it" : ""}.` : ".");
const sizeBadge = l => l.type !== "reading" && l.size && l.size !== "S"
  ? `<span class="szb${tooBig(l) ? " big" : ""}" title="${esc(sizeTitle(l))}">${l.size}</span>` : "";
function sizePill() {
  const el = $("#labSize"); if (!el) return;
  const l = lab && LABS.find(x => x.id === lab.id);
  const show = !!(l && l.type !== "reading" && l.size && (l.size !== "S" || tooBig(l)));
  el.hidden = !show; if (!show) return;
  el.className = "pill size" + (tooBig(l) ? " big" : "");
  el.textContent = `size ${l.size}${tooBig(l) ? " ⚠" : ""}`;
  el.title = sizeTitle(l);
}
// The note for a lab above this VM's size, before it starts. Resolves true to start, false to cancel.
async function sizeOk(l) {
  if (!tooBig(l)) return true;
  return !!await choose("Bigger than this VM", `<p class="warnmem">⚠ This lab is size <b>${l.size}</b>: about ${fmtMB(l.need_mb)} for its nodes.</p>
    <p>This VM is <b>${VM_SIZE}</b> (${SIZE_GB[VM_SIZE]} GB). It may run, but nothing else will fit alongside it.</p>
    <p class="muted">For more room, rerun the set-up with a bigger size, for example <code style="white-space:nowrap">./vm/up.sh --size ${l.size}</code>; your labs and progress are kept.</p>`,
    [{label: "Cancel", value: false}, {label: "Start anyway", value: true, primary: true}]);
}
const fmtDur = m => !m ? "" : m < 60 ? `${m}m` : `${Math.floor(m / 60)}h${m % 60 ? ` ${m % 60}m` : ""}`;
const seriesDots = s => s.labs.map((l, i) => { const st = labStatus(l);
  return `<a class="sdot ${st.k}" href="#${l.id}" aria-label="${i + 1}. ${esc(l.title)}${st.text ? " · " + esc(st.text) : ""}" data-tip>${DOT[st.k]}</a>`; }).join("");
const modules = labs => { const m = new Map(); labs.forEach(l => { if (!m.has(l.module)) m.set(l.module, []); m.get(l.module).push(l); }); return m; };
// Subject areas from labs/areas.yaml (loaded with the labs): modules grouped in the areas' order.
let AREAS = [];
const areaOf = ls => AREAS.find(a => a.id === ls[0].area) || {id: ls[0].area || "", title: ls[0].area || ""};
const areaStyle = a => a && a.color ? `--area: var(--${a.color.replace(/[^a-z0-9-]/gi, "")})` : "";
function areaGroups(mods) {
  const out = [];
  for (const [mod, ls] of mods) {
    const a = areaOf(ls); let g = out.find(g => g.area.id === a.id);
    if (!g) out.push(g = {area: a, mods: []});
    g.mods.push([mod, ls]);
  }
  const rank = g => { const i = AREAS.findIndex(a => a.id === g.area.id); return i < 0 ? 999 : i; };
  return out.sort((x, y) => rank(x) - rank(y));
}

// =====================================================================================
// Learner profiles and progress. Local profiles (a name, no password), stored in the VM;
// progress comes from the checks (all tasks passed once) or from "Mark lab as done".
// =====================================================================================
let PROFILE = null, PROGRESS = {labs: {}, modules: {}}, LABS = [];
const PROFILE_KEY = "pyite-profile", ASKED_KEY = "pyite-profile-asked";
const progressHooks = new Set();
const withProfile = (body = {}) => PROFILE ? {...body, profile: PROFILE.id} : body;
const labRec = id => PROGRESS.labs[pkey(id)] || {};
function labStatus(l) {   // l: a lab summary {id, tasks}
  const r = labRec(l.id), total = r.total ?? l.tasks ?? 0, n = Math.min((r.tasks || []).length, total || Infinity);
  if (r.done) return {k: "done", mark: "✓", text: r.done === "manual" ? "marked done" : "done"};
  if ((PROGRESS.modules[l.module] || {}).skipped) return {k: "skip", mark: "⤼", text: "skipped (check-in)"};
  if (n) return {k: "part", mark: "◐", text: `${n}/${total} tasks`};
  if (r.seen) return {k: "seen", mark: "◌", text: "seen (solution used)"};
  return {k: "todo", mark: "○", text: ""};
}
async function loadProgress() {
  PROGRESS = {labs: {}, modules: {}};
  if (!PROFILE) return;
  try { const p = await api("/profiles/" + PROFILE.id); PROGRESS = {labs: p.labs || {}, modules: p.modules || {}}; PROFILE.lab_mode = p.lab_mode; }
  catch (e) {   // forget the stored learner only when the server says it's gone, not on a slow or failed request (#1042)
    if (e.status === 400 && /no such profile/.test(e.message)) { PROFILE = null; store.del(PROFILE_KEY); renderProfileChip(); }
  }
}
function renderProfileChip() { $("#btnProfile").textContent = PROFILE ? `👤 ${PROFILE.name} ▾` : "👤 Who's learning? ▾"; }
function refreshProgressViews() { if (homeShown()) renderHome(); progressHooks.forEach(fn => fn()); loadNav(); }
async function useProfile(p) {
  PROFILE = p;
  if (p) store.set(PROFILE_KEY, p.id); else store.del(PROFILE_KEY);
  renderProfileChip();
  await loadProgress();
  refreshProgressViews();
}
const profileMenuPos = () => { const r = $("#btnProfile").getBoundingClientRect(); return [Math.max(8, r.right - 300), r.bottom + 4]; };
function addProfile() {
  const [x, y] = profileMenuPos();
  nameDialog(x, y, "Who's learning? Your name:", "", async name => {
    if (!name.trim()) return;
    try { await useProfile(await post("/profiles", {name})); } catch (e) { alert(e.message); }
  }, "e.g. Sam", "Start");
}
async function profileMenu() {
  const [x, y] = profileMenuPos();
  const all = await api("/profiles").catch(() => []);
  menu(x, y, [
    {hdr: "Who's learning?"},
    ...all.map(p => ({label: `${PROFILE && p.id === PROFILE.id ? "✓" : "  "}  ${p.name}`, fn: () => useProfile(p)})),
    {label: "+ Add learner", fn: addProfile},
    ...(PROFILE ? ["-",
      {label: `Rename ${PROFILE.name}…`, fn: () => nameDialog(x, y, "Rename learner", PROFILE.name, async name => {
        try { await useProfile(await post("/profiles/" + PROFILE.id, {name})); } catch (e) { alert(e.message); } }, "", "Rename")},
      // waits for a dashboard request still out for this learner, so it isn't answered 400 after the delete (#352)
      {label: `Delete ${PROFILE.name}…`, fn: async () => {
        if (!confirm(`Delete ${PROFILE.name} and all of their progress? This can't be undone.`)) return;
        try { await DASH_REQ; await post(`/profiles/${PROFILE.id}/delete`); await useProfile(null); } catch (e) { alert(e.message); } }}] : []),
  ]);
}
$("#btnProfile").onclick = e => { e.stopPropagation(); profileMenu(); };
async function initProfile() {
  // a busy server can drop the first request; try again before treating this browser as new (#1042)
  let all = null;
  for (let i = 0; i < 3 && all === null; i++) {
    all = await api("/profiles").catch(() => null);
    if (all === null) await new Promise(r => setTimeout(r, 500 * (i + 1)));
  }
  all = all || [];
  const p = all.find(x => x.id === store.get(PROFILE_KEY, ""));
  if (p) return useProfile(p);
  renderProfileChip();
  if (store.get(ASKED_KEY, "")) return;          // ask once per browser; the 👤 menu is always there
  store.set(ASKED_KEY, "1");
  setTimeout(() => all.length ? profileMenu() : addProfile(), 300);
}
async function setLabDone(done) {
  if (!PROFILE || !lab) return;
  try { PROGRESS.labs[pkey(lab.id)] = await post(`/profiles/${PROFILE.id}/labs/${lab.id}`, {action: done ? "done" : "undone"}); }
  catch (e) { alert(e.message); }
  refreshProgressViews();
}

// ---------------------------------------------------------------- home page
const homeShown = () => !$("#home").hidden;
function showHome() {
  $("#drawer").classList.remove("open");
  $("#home").hidden = false;
  document.body.classList.add("home");
  $("#labTitle").textContent = "Home";
  document.title = "PYITE";
  renderHome();
  if (LABS.length) renderNav();
}
function hideHome() { $("#home").hidden = true; document.body.classList.remove("home"); }
// The home page is a dashboard (Gitea #298): course progress in tasks, lab time, the lab to continue,
// one compact row per module (its labs are in the Labs menu) and recent activity. The numbers come
// from the server (progress.dashboard), which weighs each lab by its tasks and keeps assisted work apart.
let DASH = null, DASH_SEQ = 0, DASH_REQ = Promise.resolve();   // DASH_REQ: the dashboard request in flight
// "(3% assisted)", "(2% skipped)" or "(5% assisted or skipped)" after the course's task count
const lightNote = c => !(c.assisted || c.skipped) ? "" : ` (${c.light_pct || "<1"}% ${c.assisted && c.skipped ? "assisted or skipped" : c.assisted ? "assisted" : "skipped"})`;
const fmtHM = s => { const m = Math.round((s || 0) / 60); return m < 60 ? `${m} m` : `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, "0")} m`; };
// Which subjects are open on the home page: {areaId: true|false}, per browser; ones not in it use the default.
const homeFolds = () => { try { return JSON.parse(localStorage.getItem("pyite.homeFolds") || "{}"); } catch { return {}; } };
const saveHomeFolds = f => { try { localStorage.setItem("pyite.homeFolds", JSON.stringify(f)); } catch { /* private mode */ } };
// A module's title, without the folder's number (user, Dec 15: areas and modules outgrew one running count).
// The folder name (02-switching) still sets the order; only modules without a title show it.
const modName = (mod, ls) => (ls && ls[0] && ls[0].module_title) || mod;
// a lab that counts in full for the course: done (a reading lesson: marked read), the solution used, or its module skipped
const credited = l => { const r = labRec(l.id);
  return !!(r.done || r.seen || (PROGRESS.modules[l.module] || {}).skipped); };
// Prerequisites as data (#1478): a module's requires: (with its after:) and a lesson's own. Shown, never
// enforced: a module is met once its check-in passed or all its lessons are done, a lesson once it is done.
const prereqList = l => { const seen = new Set();
  return [...(l.module_requires || []), ...(l.requires || [])].filter(t => { const k = t.kind + ":" + t.ref; return !seen.has(k) && seen.add(k); }); };
function prereqInfo(t) {   // {met, why, label, href|mod}
  if (t.kind === "lab") {
    const l = ALL_LABS.find(x => x.id === t.ref), shown = l && (counterpart(l.id) || l.id);
    const sl = shown && ALL_LABS.find(x => x.id === shown) || l;
    const met = !!(sl && credited(sl));
    return {met, why: met ? (labRec(sl.id).done ? "done" : "skipped with a check-in") : "not done yet",
      label: sl ? `${modName(sl.module, [sl])} › ${sl.title}` : t.ref, area: sl ? areaOf([sl]).title : "", href: sl ? "#" + sl.id : null, icon: sl ? kindIcon(sl) : ""};
  }
  if (t.kind === "series") {   // a series: met once every step is done; the link opens the first one not done
    const st = LABS.filter(l => l.series && (l.series.id === t.ref || l.series.id === t.ref + "-frr"))
      .concat(ALL_LABS.filter(l => l.series && l.series.id === t.ref)).filter((l, i, a) => a.indexOf(l) === i && visibleInMode(l));
    const met = st.length > 0 && st.every(credited), go = st.find(l => !credited(l)) || st[0];
    return {met, why: met ? "done" : st.length ? `${st.filter(credited).length} of ${st.length} steps done` : "not done yet",
      label: go ? `${modName(go.module, [go])} › ${go.series.title}` : t.ref, area: go ? areaOf([go]).title : "", href: go ? "#" + go.id : null, icon: go ? kindIcon(go) : ""};
  }
  const ls = LABS.filter(l => l.module === t.ref), all = ls.length ? ls : ALL_LABS.filter(l => l.module === t.ref);
  const mrec = PROGRESS.modules[t.ref] || {}, ck = mrec.checkin && mrec.checkin.passed;
  const done = ls.length > 0 && ls.every(credited);
  const a = all.length ? areaOf(all) : null;
  return {met: !!(mrec.skipped || ck || done), why: mrec.skipped || ck ? "check-in passed" : done ? "done" : "not done yet",
    label: `${a && a.title ? a.title + " › " : ""}${modName(t.ref, all)}`, mod: t.ref, icon: ""};
}
const dayName = t => { const d = new Date(t * 1000), now = new Date(), days = Math.round((new Date(now.toDateString()) - new Date(d.toDateString())) / 864e5);
  return days === 0 ? "today" : days === 1 ? "yesterday" : days < 7 ? d.toLocaleDateString(undefined, {weekday: "short"}) : d.toLocaleDateString(undefined, {month: "short", day: "numeric"}); };
// open the Labs menu at one module: filter cleared, the module unfolded and scrolled into view
function showModuleInNav(mod) {
  navFilter = ""; navShell(); $("#navq").value = ""; searchDrawerLine("");
  navFold["m:" + mod] = true;
  const ml = (LABS || []).find(l => l.module === mod);
  if (ml && ml.area) navFold["a:" + ml.area] = true;   // the module's subject too
  try { localStorage.setItem(NAV_KEY, JSON.stringify(navFold)); } catch {}
  renderNav();
  $("#drawer").classList.add("open");
  const f = $$("#navlist .dmod").find(x => x.dataset.k === "m:" + mod);
  if (f) { f.scrollIntoView({block: "start"}); f.classList.add("flash"); setTimeout(() => f.classList.remove("flash"), 1600); }
}
function renderHome() {
  drawHome();
  if (!PROFILE) { DASH = null; return; }
  const seq = ++DASH_SEQ, pid = PROFILE.id;
  DASH_REQ = api(`/profiles/${pid}/dashboard`).then(d => { if (d && d.gone) return; if (seq === DASH_SEQ && PROFILE && PROFILE.id === pid) { DASH = d; if (homeShown()) drawHome(); } }).catch(() => {});
}
function drawHome() {
  const learn = LABS.filter(l => l.track !== "demo" && l.module !== "90-my-labs" && !l.id.startsWith("demo-"));
  const dash = PROFILE && DASH && DASH.mode === labMode() ? DASH : null;
  const recent = learn.filter(l => labRec(l.id).opened).sort((a, b) => labRec(b.id).opened - labRec(a.id).opened);
  const cont = PROFILE && recent.find(l => !credited(l));
  const next = cont || learn.find(l => !credited(l));
  // ---- stat tiles
  const bar = (pct, ast, cls = "") => `<div class="bar2 ${cls}" role="img" aria-label="${pct}% done${ast ? `, ${ast}% with the solution` : ""}"><i class="own" style="width:${pct - ast}%"></i><i class="ast" style="width:${ast}%"></i></div>`;
  const tile = (label, big, sub, tip, extra = "") => `<div class="htile"${tip ? ` title="${esc(tip)}"` : ""}><div class="tl">${label}</div><div class="tv">${big}</div>${extra}<div class="ts muted">${sub}</div></div>`;
  let tiles;
  if (PROFILE) {
    const c = dash ? dash.course : null, t = dash ? dash.time : null;
    tiles = c ? [
      tile("Course", `${c.pct}%`, `${c.own + c.assisted + c.skipped} of ${c.tasks} tasks${lightNote(c)}`,
        `Tasks done across the course: ${c.own + c.assisted + c.skipped} of ${c.tasks}. Each lab counts its tasks; a reading lesson counts once read.`
        + (c.assisted ? ` ${c.assisted} came from Start solved or Apply solution (assisted).` : "")
        + (c.skipped ? ` ${c.skipped} are in modules you skipped with a passed check-in.` : "")
        + (c.assisted || c.skipped ? " They are the lighter part of the bars." : ""), bar(c.pct, c.light_pct)),
      tile("Labs done", `${c.labs_done} / ${c.labs}`, [c.labs_assisted && `${c.labs_assisted} with the solution`, c.labs_skipped && `${c.labs_skipped} skipped`].filter(Boolean).join(", ") || "labs and reading lessons",
        "Labs and reading lessons finished, in the lab versions you're using"),
      tile("Lab time", fmtHM(t.run), `running · active ${fmtHM(t.active)}`,
        "Running: how long your labs ran after you started them. Active: how long you had a lab's page in front of you and in use."),
      tile("This week", fmtHM(t.week_run), `running · active ${fmtHM(t.week_active)}`, "Since Monday: running and active lab time"),
    ].join("") : tile("Course", "…", "loading");
  } else {
    const tasks = learn.reduce((a, l) => a + (l.type === "reading" ? 1 : Math.max(1, l.tasks || 0)), 0);
    tiles = [
      tile("Course", `${learn.length} labs`, `${tasks} tasks · ${learn.filter(l => l.type === "reading").length} reading lessons`, "Every lab and reading lesson in the lab versions shown"),
      tile("Modules", `${modules(learn).size}`, "from the basics up", ""),
      tile("Time to work through", fmtHM(mins(learn) * 60), "the labs' own estimates", "The sum of the labs' estimated durations"),
    ].join("");
  }
  // ---- continue card
  const st = next && labStatus(next), rec = next ? labRec(next.id) : {}, total = next ? (rec.total ?? next.tasks ?? 0) : 0;
  const taskAt = next && next.type !== "reading" && total && st.k === "part" ? ` · Task ${Math.min((rec.tasks || []).length + 1, total)}/${total}` : "";
  const card = next ? `<div class="hcard hcont"><span class="muted">${cont ? "Continue:" : PROFILE && recent.length ? "Up next:" : "Start here:"}</span>
      ${kindIcon(next)}<b>${esc(next.title)}</b><span class="muted">(${esc(modName(next.module, [next]))})${taskAt}${next.running ? " · running" : ""}</span>
      <span class="spacer"></span><a class="btn primary" href="#${next.id}">Open ▶</a></div>`
    : `<div class="hcard"><b>Every lab is done. 🎉</b></div>`;
  const who = PROFILE ? "" : `<div class="hcard"><div class="hrow">Pick who's learning to keep track of your progress and lab time.<span class="spacer"></span><button class="primary who">👤 Choose</button></div></div>`;
  // ---- module rows, lightly grouped by subject area
  const groups = areaGroups(modules(learn));
  const modRow = ([mod, ls]) => {
    const m = dash && dash.modules[mod], mrec = PROGRESS.modules[mod] || {}, ck = mrec.checkin;
    const nx = ls.find(l => !credited(l));
    const tip = [`${modName(mod, ls)}: ${ls.length} labs${fmtDur(mins(ls)) ? ", about " + fmtDur(mins(ls)) : ""}`];
    if (m) tip.push(`${m.labs_done}/${m.labs} labs done, ${m.own + m.assisted + m.skipped}/${m.tasks} tasks${m.assisted ? `, ${m.assisted} assisted` : ""}${m.skipped ? `, ${m.skipped} skipped` : ""}`,
      `Lab time: running ${fmtHM(m.time.run)}, active ${fmtHM(m.time.active)}; this week ${fmtHM(m.time.week_run)} / ${fmtHM(m.time.week_active)}`);
    const reqs = (ls[0].module_requires || []).map(prereqInfo);   // requires: and after: (#1478)
    if (reqs.length) tip.push(`Builds on: ${reqs.map(p => `${p.label}${PROFILE ? (p.met ? " ✓" : " (not yet)") : ""}`).join(", ")}. A guide, not a gate.`);
    tip.push("Click to see its labs in the Labs menu");
    const done = m && m.pct === 100;
    const ckin = !PROFILE || !CHECKINS[mod] ? "" : mrec.skipped
      ? `<span class="muted ckdone">⤼ skipped${ck ? ` · ${ck.score}/${ck.of}` : ""}</span><button class="link unskip" data-m="${esc(mod)}" title="Show this module's labs as not done again">undo</button>`
      : m && !m.own && !m.assisted ? `<button class="ckin" data-m="${esc(mod)}" title="Know this already? ${CHECKINS[mod].ask} quick questions: pass ${CHECKINS[mod].pass} to skip this module">Check-in?</button>` : "";
    const nextLink = nx && !mrec.skipped ? `<a class="mnext" href="#${nx.id}" title="${esc(nx.title)}">${PROFILE && m && (m.own || m.assisted) ? "Next" : "Start"}: ${kindIcon(nx)}${esc(nx.title)} ▶</a>` : "";
    return `<div class="mrow${done ? " done" : ""}" data-m="${esc(mod)}" title="${esc(tip.join("\n"))}">
      <button class="mname" data-m="${esc(mod)}">${esc(modName(mod, ls))}${ls.some(l => l.running) ? '<span class="dot"></span>' : ""}</button>
      ${PROFILE ? (m ? bar(m.pct, m.light_pct) + `<span class="mpct">${m.pct}%</span><span class="mdone">${done ? "✓" : ""}</span>`
                     : `<div class="bar2"></div><span class="mpct"></span><span class="mdone"></span>`)
                : `<span class="mcount muted">${ls.length} labs</span><span class="mpct muted">${fmtDur(mins(ls))}</span><span class="mdone"></span>`}
      <span class="mnextc">${nextLink}</span><span class="mck">${reqBadge(mod, reqs)}${ckin}</span></div>`;
  };
  // what a module builds on (#1478, user Dec 23): ⚑ N to do / ✓ ready; a click opens the first one not met
  const reqItem = p => `${p.label}${PROFILE ? (p.met ? " ✓" : " (not yet)") : ""}`;
  function reqBadge(mod, reqs) {
    if (!reqs.length) return "";
    const todo = reqs.filter(p => !p.met), tip = `Builds on: ${reqs.map(reqItem).join(", ")}. A guide, not a gate: click to open ${PROFILE && todo.length ? "the first one not done yet" : "the first one"}.`;
    const [cls, text] = !PROFILE ? ["", `⚑ builds on ${reqs.length}`] : todo.length ? ["todo", `⚑ ${todo.length} to do`] : ["ok", "✓ ready"];
    const i = reqs.indexOf((PROFILE && todo[0]) || reqs[0]);
    return `<button class="link mreq ${cls}" data-m="${esc(mod)}" data-i="${i}" title="${esc(tip)}">${text}</button>`;
  }
  const openReq = p => { if (p.href) location.hash = p.href; else showModuleInNav(p.mod); };
  // an area's prerequisites in other areas, one line under its title
  const areaReqs = (a, ms) => { const seen = new Set(), out = [];
    for (const [, ls] of ms) for (const t of ls[0].module_requires || []) {
      const k = t.kind + ":" + t.ref; if (seen.has(k)) continue; seen.add(k);
      const tl = ALL_LABS.find(l => t.kind === "lab" ? l.id === t.ref : l.module === t.ref);
      if (tl && tl.area !== a.id) out.push(t);
    }
    return out; };
  const areaReqLine = (a, ms) => { const ts = areaReqs(a, ms); if (!ts.length) return "";
    return `<div class="mareq muted" data-a="${esc(a.id)}">builds on: ${ts.map((t, i) => { const p = prereqInfo(t);
      if (p.area) p.label = `${p.area} › ${p.label}`;   // a lesson or series: its area too, as a module's label has
      return `<button class="link areq${PROFILE ? (p.met ? " ok" : " todo") : ""}" data-a="${esc(a.id)}" data-i="${i}" title="${esc(p.label)}: ${PROFILE ? esc(p.why) : "a guide, not a gate"}">${esc(p.label)}${PROFILE ? (p.met ? " ✓" : " ○") : ""}</button>`; }).join(" · ")}</div>`; };
  // Subjects fold (user, Dec 15): with Linux, Cybersecurity and Telephony next to Networking, every module open
  // made the page very long. The learner's choice is kept; until they choose, only the subject of the lab to
  // continue is open.
  const folds = homeFolds(), nextArea = next && (groups.find(g => g.mods.some(([mod]) => mod === next.module)) || {}).area;
  const areaOpen = a => groups.length < 2 || (a.id in folds ? folds[a.id] : !nextArea || a.id === nextArea.id);
  const areaSum = ms => { const all = ms.flatMap(([, ls]) => ls);
    const nm = `${ms.length} module${ms.length === 1 ? "" : "s"}`;   // "1 module" (#1015)
    if (!PROFILE || !dash) return `${nm} · ${all.length} lab${all.length === 1 ? "" : "s"}`;
    const ds = ms.map(([mod]) => dash.modules[mod]).filter(Boolean), done = ds.reduce((n, m) => n + m.labs_done, 0), of = ds.reduce((n, m) => n + m.labs, 0);
    return `${nm} · ${done}/${of} labs done`; };
  const mods = groups.map(({area: a, mods: ms}) => { const open = areaOpen(a);
    return `${groups.length > 1 ? `<button class="marea${open ? " open" : ""}" data-a="${esc(a.id)}" style="${areaStyle(a)}" aria-expanded="${open}"><span class="mtw">${open ? "▾" : "▸"}</span>${esc(a.title)}${a.note ? `<span class="muted">${esc(a.note)}</span>` : ""}<span class="spacer"></span><span class="msum muted">${areaSum(ms)}</span></button>` : ""}${open ? areaReqLine(a, ms) + ms.map(modRow).join("") : ""}`; }).join("");
  // ---- recent activity
  const ev = dash ? dash.recent.map(e => { const l = ALL_LABS.find(x => x.id === e.lab) || {};
    return e.kind === "done" ? `<span class="rev">✓ ${kindIcon(l.id ? l : null)}<a href="#${esc(e.lab)}">${esc(l.title || e.lab)}</a> <span class="muted">(${dayName(e.t)})</span></span>`
      : `<span class="rev">check-in ${esc(modName(e.module, modules(ALL_LABS).get(e.module)))} ${e.score}/${e.of}${e.passed ? " ⤼ skipped" : ""} <span class="muted">(${dayName(e.t)})</span></span>`; }) : [];
  const recentHtml = PROFILE && dash ? `<div class="hrecent"><span class="muted">Recent:</span> ${ev.length ? ev.join('<span class="muted"> · </span>') : '<span class="muted">nothing yet: finish a lab or try a check-in</span>'}</div>` : "";
  $("#home").innerHTML = `<div class="hwrap dash"><h2>${PROFILE ? `Welcome back, ${esc(PROFILE.name)}` : "Welcome to PYITE"}</h2>${who}
    <div class="htiles">${tiles}</div>${card}
    <div class="mhead"><h3>Modules</h3><span class="muted">click a subject to open or close it, a module to see its labs</span>${groups.length > 1 ? '<span class="spacer"></span><button class="link mall" data-open="1">open all</button><button class="link mall" data-open="">close all</button>' : ""}</div><div class="mlist${PROFILE ? "" : " anon"}">${mods}</div>${recentHtml}</div>`;
  const w = $(".who", $("#home")); if (w) w.onclick = e => { e.stopPropagation(); profileMenu(); };
  $$("#home .mname").forEach(b => b.onclick = e => { e.stopPropagation(); showModuleInNav(b.dataset.m); });
  $$("#home .ckin").forEach(b => b.onclick = () => runCheckin(b.dataset.m));
  $$("#home .mreq").forEach(b => b.onclick = e => { e.stopPropagation();
    const ls = modules(learn).get(b.dataset.m) || [], t = (ls[0] && ls[0].module_requires || [])[+b.dataset.i];
    if (t) openReq(prereqInfo(t)); });
  $$("#home .areq").forEach(b => b.onclick = () => { const g = groups.find(g => g.area.id === b.dataset.a);
    const t = g && areaReqs(g.area, g.mods)[+b.dataset.i]; if (t) openReq(prereqInfo(t)); });
  $$("#home .marea").forEach(b => b.onclick = () => { const f = homeFolds(); f[b.dataset.a] = !b.classList.contains("open"); saveHomeFolds(f); renderHome(); });
  $$("#home .mall").forEach(b => b.onclick = () => { const f = {}; groups.forEach(g => f[g.area.id] = !!b.dataset.open); saveHomeFolds(f); renderHome(); });
  $$("#home .unskip").forEach(b => b.onclick = async () => {
    await post(`/checkins/${encodeURIComponent(b.dataset.m)}/unskip`, withProfile()).catch(e => alert(e.message));
    await loadProgress(); refreshProgressViews(); });
}

// Active lab time (Gitea #299): while a lab's page is in front and used in the last 5 minutes, count the
// time; every 30 s (and when the page is hidden or another lab opens) report it to the server.
const ACTIVE = {input: Date.now(), tick: Date.now(), ms: 0, lab: null};
["pointerdown", "pointermove", "keydown", "wheel", "touchstart"].forEach(ev => addEventListener(ev, () => { ACTIVE.input = Date.now(); }, {passive: true, capture: true}));
setInterval(() => {
  const now = Date.now(), dt = Math.min(now - ACTIVE.tick, 10000); ACTIVE.tick = now;
  const id = lab && !homeShown() && PROFILE ? lab.id : null;
  if (id !== ACTIVE.lab) { sendBeat(); ACTIVE.lab = id; }
  // focus, not just visible: the viewer window counts its own time, and only one window has focus at a time
  if (id && document.visibilityState === "visible" && document.hasFocus() && now - ACTIVE.input < 5 * 60e3) ACTIVE.ms += dt;
}, 5000);
function sendBeat(keepalive = false) {
  const secs = Math.round(ACTIVE.ms / 1000), id = ACTIVE.lab;
  if (!secs || !id || !PROFILE) { if (!id) ACTIVE.ms = 0; return; }
  ACTIVE.ms = 0;
  fetch(`/api/profiles/${PROFILE.id}/labs/${encodeURIComponent(id)}`, {method: "POST", headers: {"Content-Type": "application/json"}, keepalive,
    body: JSON.stringify({action: "beat", secs, tz: -new Date().getTimezoneOffset()})}).catch(() => {});
}
setInterval(sendBeat, 30000);
document.addEventListener("visibilitychange", () => { if (document.visibilityState === "hidden") sendBeat(true); });
addEventListener("pagehide", () => sendBeat(true));

// =====================================================================================
// Module check-in: a short quiz in a modal. The server grades each answer.
// =====================================================================================
let CHECKINS = {};
async function runCheckin(mod) {
  let quiz; try { quiz = await post(`/checkins/${encodeURIComponent(mod)}/start`, {}); } catch (e) { return alert(e.message); }
  const ov = document.createElement("div"); ov.className = "qover";
  ov.innerHTML = `<div class="quiz" role="dialog" aria-modal="true" aria-label="Check-in: ${esc(mod)}"></div>`;
  document.body.appendChild(ov);
  const box = $(".quiz", ov), close = () => { ov.remove(); document.removeEventListener("keydown", esc_); };
  const esc_ = e => { if (e.key === "Escape") close(); };
  document.addEventListener("keydown", esc_);
  let n = 0, right = 0;
  const head = () => `<div class="qhead"><b>Check-in: ${esc(mod)}</b><span class="muted">${Math.min(n + 1, quiz.questions.length)} / ${quiz.questions.length}</span><button class="icon qx" aria-label="Close" data-tip>✕</button></div>`;
  const wire = () => { $(".qx", box).onclick = close; };
  const ask = () => {
    const q = quiz.questions[n];
    box.innerHTML = head() + `<p class="qq">${esc(q.q)}</p><div class="qopts">${q.options.map((o, i) =>
      `<label><input type="radio" name="qo" value="${i}"><span>${esc(o)}</span></label>`).join("")}</div>
      <div class="qfoot"><span class="qwhy"></span><span class="spacer"></span><button class="qskip">Skip</button><button class="primary qgo" disabled>Answer</button></div>`;
    wire();
    $$(".qopts input", box).forEach(i => i.onchange = () => $(".qgo", box).disabled = false);
    const grade = async choice => {
      let r; try { r = await post("/checkins/answer", {token: quiz.token, n, choice}); } catch (e) { return alert(e.message); }
      if (r.ok) right++;
      $$(".qopts label", box).forEach((l, i) => { l.classList.toggle("right", i === r.right); l.classList.toggle("wrong", i === choice && !r.ok); $("input", l).disabled = true; });
      $(".qwhy", box).innerHTML = `${r.ok ? "✓ Right." : choice === null ? "Skipped." : "✗ Not quite."} ${esc(r.why)}${r.ok ? "" : ` <a href="#${esc(r.lab)}" class="qlab">${esc(r.lab_title)}</a>`}`;
      $$(".qlab", box).forEach(a => a.onclick = close);
      $(".qskip", box).remove();
      const go = $(".qgo", box); go.disabled = false; go.textContent = n + 1 < quiz.questions.length ? "Next ▶" : "See result";
      go.onclick = () => { n++; n < quiz.questions.length ? ask() : finish(); }; go.focus();
    };
    $(".qgo", box).onclick = () => grade(+$(".qopts input:checked", box).value);
    $(".qskip", box).onclick = () => grade(null);
  };
  const finish = async () => {
    let r; try { r = await post("/checkins/finish", withProfile({token: quiz.token})); } catch (e) { return alert(e.message); }
    const titles = r.review.map(id => { const l = LABS.find(x => x.id === id);
      return `<li>${l ? kindIcon(l) : ""}<a href="#${esc(id)}" class="qlab">${esc(KNOWN_LABS.get(id) || id)}</a></li>`; }).join("");
    box.innerHTML = head() + `<h3 class="qres">${r.score} / ${r.of} ${r.passed ? "— passed" : ""}</h3>
      <p>${r.passed ? `You know this module. It's marked <b>skipped</b>${PROFILE ? "" : " (pick who's learning to keep that)"}; its labs stay open whenever you want them.`
        : `You need ${quiz.pass} to skip ahead. Working through the module is the quickest way there.`}</p>
      ${titles ? `<p class="muted">${r.passed ? "Worth a look anyway:" : "Brush up on:"}</p><ul class="qrev">${titles}</ul>` : ""}
      <div class="qfoot"><span class="spacer"></span><button class="qagain">Try again</button><button class="primary qdone">Done</button></div>`;
    wire();
    $$(".qlab", box).forEach(a => a.onclick = close);
    $(".qdone", box).onclick = close;
    $(".qagain", box).onclick = () => { close(); runCheckin(mod); };
    await loadProgress(); refreshProgressViews();
  };
  ask();
}
$("header h1").onclick = () => { location.hash = ""; };

// A link to the other version of a lab opens the one this mode lists, and the workbook says so (Gitea #349).
// REDIRECT: the last such swap, until the lab it went to opens. AS_LINKED: versions opened from that
// note's link, which this page then opens as they are.
const REDIRECT = {from: null, to: null}, AS_LINKED = new Set();
async function openLab(id) {
  const alt = !AS_LINKED.has(id) && counterpart(id);
  if (alt) { Object.assign(REDIRECT, {from: id, to: alt}); location.replace("#" + alt); return; }
  const via = REDIRECT.to === id ? REDIRECT.from : null;
  REDIRECT.from = REDIRECT.to = null;
  $("#drawer").classList.remove("open");
  hideHome();
  stopShow();
  // until this lab has loaded, the header buttons would act on the one before it (updateState re-enables them)
  ["#btnStart", "#btnPlay", "#btnStartSolved", "#btnSolve", "#btnReset", "#btnStop"].forEach(s => $(s).disabled = true);
  $("#state").className = "pill"; $("#state").textContent = "loading…";
  setupPill(null);   // the lab before's setup state isn't this one's
  const d = await api("/labs/" + id);
  if (location.hash.slice(1) !== id) return;   // left (home, or another lab) while this one was loading
  lab = d;
  lab.via = via;   // the id the link named, when this is the other version of it
  if (LABS.length) renderNav();
  $("#labTitle").textContent = lab.title;
  if (lab.variant_of) $("#labTitle").insertAdjacentHTML("beforeend", ` <span class="vtag" title="The FRR-only version of ${esc(lab.variant_of)}">FRR version</span>`);
  sizePill();
  // every lab opens in the full-window viewer: a big lab's boxes, or a flat map
  $("#btnViewer").hidden = lab.type === "reading";
  $("#btnViewer").classList.toggle("primary", lab.track === "big");   // a big lab is meant to be watched there
  $("#btnViewer").onclick = () => window.open("/viewer.html#" + encodeURIComponent(lab.id), "pyite-viewer-" + lab.id);
  document.title = `${lab.title} · PYITE`;
  document.body.classList.toggle("reading", lab.type === "reading");   // no lab buttons for a lesson
  selectedFlow = null; flowData = []; prevCounters = null; addrMap = null;
  restoreLayout();
  updateState();
  if (PROFILE) post(`/profiles/${PROFILE.id}/labs/${id}`, {action: "open"}).then(r => { PROGRESS.labs[pkey(id)] = r; }).catch(() => {});
}

async function updateState() {
  if (!lab || lab.type === "reading") return;
  const d = await api("/labs/" + lab.id).catch(() => null);
  if (!d) return;
  const was = lab.running;
  lab.running = d.running; lab.job = d.job;
  const busy = d.job && d.job.state === "running";
  const st = $("#state");
  st.className = "pill " + (busy ? "busy" : d.running ? "run" : "");
  st.textContent = busy ? ({start: "deploying…", reset: "resetting…"}[d.job.action] || "stopping…") : d.running ? "running"
    : d.series && d.topo_up ? `series at lab ${d.series_at || "?"}` : "stopped";
  if (STOPPING === lab.id && (d.running || d.topo_up)) { st.textContent = "stopping…"; st.className = "pill busy"; }
  if (d.job && d.job.state === "error") st.textContent += " (last action failed)";
  // BGP still coming up after a start (peers.bgp_wait): a muted note beside the state, gone once it's up
  const bw = $("#bgpWait"), w = !busy && d.running && d.bgp_wait;
  const n = w && w.total ? `${w.up}/${w.total} up` : "";
  bw.hidden = !w; bw.textContent = !w ? "" : w.state === "converging" ? `BGP converging${n ? " · " + n : "…"}` : `BGP ${n}`;
  bw.title = !w ? "" : w.text + (w.state === "converging" ? ". The lab is up, but its BGP sessions are still coming up: routes and pings may fail until they are."
    : ". Some BGP sessions haven't come up since the lab started. The topology's peering chips show which.");
  setupPill(!busy && d.setup_failed);
  $("#btnStart").disabled = busy || d.running;
  $("#btnStart").textContent = d.series && d.topo_up && !d.running ? "Move here" : "Start";
  $("#btnStart").title = d.series && d.topo_up && !d.running ? "The series is running at another lab: bring it to the start of this one, without redeploying" : "";
  const ni = notInstalled(d);   // its images are left out of this install: nothing here can start it
  if (ni) { $("#btnStart").disabled = true; $("#btnStart").title = `Not installed: this lab needs the ${d.not_installed.join(", ")} images (see the note above the workbook)`; }
  lab.topo_up = d.topo_up;
  if (d.web) lab.web = d.web;   // page ports (Windows) are given out while the lab runs
  webHooks.forEach(f => f());   // lab web pages open only while the topology is up
  $("#btnStartSolved").disabled = busy || d.running || !d.has_solution || ni;
  $("#btnSolve").disabled = busy || !d.running || !d.has_solution;
  // a series running at another lab can be stopped from any of its labs
  stopButton(d, busy);
  $("#btnPlay").disabled = busy || !!lab.troubleshooting || ni;
  $("#btnPlay").title = lab.troubleshooting ? "Troubleshooting labs aren't played: it would give the tickets away"
    : d.running ? "Watch the lab played on the running topology: narrated, step by step" : "Start the lab and watch it played: narrated, step by step";
  $("#btnReset").disabled = busy || !d.running;
  const resetDone = lab._wasBusy && !busy && d.job && d.job.action === "reset";
  lab._wasBusy = busy;
  if (was !== d.running || resetDone) { addrMap = null; Object.values(terms).forEach(t => t.reconnect && t.reconnect()); }
  const hint = T(".hint");
  if (hint) hint.textContent = busy ? ({start: "Deploying the lab… the map comes alive when it is up", reset: "Resetting the lab…"}[d.job.action] || "Stopping the lab…")
    : d.running ? "Click a node for its page and CLI · click a link to capture · right-click a node or link for more" : d.series && d.topo_up ? `The series is running at lab ${d.series_at || "?"} — press Move here to bring it to this lab` : "Lab is stopped — press Start to deploy it";
  if (!d.running && cy) cy.edges(".link").removeClass("up down load fwd rev");
  clearTimeout(pollTimer);
  pollTimer = setTimeout(updateState, STOPPING ? 1500 : busy || w ? 3000 : 10000);
  if (d.job && d.job.state === "error" && !lab._shownErr) { lab._shownErr = true; alert(d.job.action + " failed:\n\n" + d.job.log.slice(-2000)); }
  if (busy) lab._shownErr = false;
  loadNav();
}
// Next lab ▶ in a series: the server applies this lab's solution on the way (marked "seen" if not done)
const nextLabId = () => lab && lab.series && lab.series.labs[lab.series.step];
async function nextLab() {
  const nid = nextLabId(); if (!nid) return;
  if (lab.topo_up) {
    const others = await othersChoice(lab); if (!others) return;
    try { await post(`/labs/${nid}/start`, withProfile({others})); } catch (e) { return alert(e.message); }
  }
  location.hash = nid;
}
const nextLabBtn = () => nextLabId() ? `<button class="primary nextlab" title="Open the next lab of this series${lab.topo_up ? (lab.series.next === "redeploy" ? "; the topology is redeployed and the earlier labs' solutions applied, so it starts from the reference state" : "; the running topology moves on without a redeploy") : ""}">Next lab ▶</button>` : "";
// A small dialog with buttons; resolves to the chosen button's value, or null on cancel.
// A node's setup script failed in this deploy (#1948, the server's setup_failed: only failed nodes, each with
// its command, exit code and last lines): an amber pill beside the state; a click shows what failed and how
// to start again. Gone after a good start or a stop.
function setupPill(failed) {
  const p = $("#setupFail"), nodes = Object.keys(failed || {}).sort();
  p.hidden = !nodes.length;
  if (!nodes.length) { p.textContent = ""; p.onclick = null; return; }
  p.textContent = `⚠ setup failed on ${nodes.join(", ")}`;
  p.title = "A node's setup script stopped with an error, so this lab came up only partly built. Click for its last lines.";
  p.onclick = () => choose("Setup failed", nodes.map(n => {
    const f = failed[n], rc = f.rc == null ? "an error" : `exit code ${f.rc}`;
    return `<p>The setup script of node <b>${esc(n)}</b> stopped with ${esc(rc)}, so this lab came up only partly built.</p>` +
      (f.tail && f.tail.length ? `<p>Its last lines:</p><pre class="setuptail">${esc(f.tail.join("\n"))}</pre>` : "");
  }).join("") + "<p>Try <b>Reset</b>: it starts the lab again from scratch. If it fails again, the machine may be short of memory or the lab has a bug: please report it.</p>",
    [{label: "OK", primary: true, value: true}]);
}

function choose(title, html, buttons) {
  return new Promise(done => {
    const ov = document.createElement("div"); ov.className = "qover";
    ov.innerHTML = `<div class="quiz" role="dialog" aria-modal="true" aria-label="${esc(title)}"><div class="qhead"><b>${esc(title)}</b><button class="icon qx" aria-label="Cancel" data-tip>✕</button></div>
      <div class="qbody">${html}</div><div class="qfoot"><span class="spacer"></span>${buttons.map((b, i) => `<button data-i="${i}" class="${b.primary ? "primary" : ""}" title="${esc(b.title || "")}">${esc(b.label)}</button>`).join("")}</div></div>`;
    document.body.appendChild(ov);
    const end = v => { ov.remove(); document.removeEventListener("keydown", key); done(v); };
    const key = e => { if (e.key === "Escape") end(null); };
    document.addEventListener("keydown", key);
    $(".qx", ov).onclick = () => end(null);
    ov.onclick = e => { if (e.target === ov) end(null); };
    ov.querySelectorAll(".qfoot button").forEach(b => b.onclick = () => end(buttons[+b.dataset.i].value));
    const pri = $(".qfoot button.primary", ov); if (pri) pri.focus();
  });
}
// =====================================================================================
// Lab sharing (P06): import a pack from a file or a URL, review it, then install it; list, export and
// remove installed packs. Exporting one lab is in the Panels menu.
// =====================================================================================
async function importDialog() {
  $("#drawer").classList.remove("open");
  const ov = document.createElement("div"); ov.className = "qover";
  ov.innerHTML = `<div class="quiz imp" role="dialog" aria-modal="true" aria-label="Import labs"></div>`;
  document.body.appendChild(ov);
  const box = $(".imp", ov);
  let staged = null;
  const close = () => { if (staged) post(`/packs/import/${staged.token}/discard`).catch(() => {}); ov.remove(); document.removeEventListener("keydown", key); };
  const key = e => { if (e.key === "Escape") close(); };
  document.addEventListener("keydown", key);
  ov.onclick = e => { if (e.target === ov) close(); };
  const head = t => `<div class="qhead"><b>${esc(t)}</b><button class="icon qx" aria-label="Close" data-tip>✕</button></div>`;
  const wire = () => { $(".qx", box).onclick = close; };
  const start = async (msg = "") => {
    staged = null;
    const installed = await api("/packs").catch(() => []);
    box.innerHTML = head("Import labs") + `
      <p class="muted">Add a set of labs someone shared with you: a <code>.pyite.tgz</code> file, or its address.
      You'll see what's in it before anything is installed.</p>
      <div class="improw"><input type="file" class="impfile" accept=".tgz,.gz,application/gzip"></div>
      <div class="improw"><input type="url" class="impurl" placeholder="or https://… address of a .pyite.tgz file"></div>
      ${msg ? `<p class="imperr">${esc(msg)}</p>` : ""}
      <div class="qfoot"><span class="spacer"></span><button class="impcancel">Cancel</button><button class="primary impgo" disabled>Review ▶</button></div>
      ${installed.length ? `<h4>Installed packs</h4><table class="hops imppacks">${installed.map(p => `<tr><td><b>${esc(p.title)}</b> <span class="muted">${esc(p.id)}</span></td><td class="muted">${p.labs} lab${p.labs === 1 ? "" : "s"}</td>
        <td><a class="btn" href="/api/packs/${encodeURIComponent(p.id)}/export" download title="Save this pack as one file to share">⤓ Export</a>${p.mine ? "" : ` <button class="impdel" data-id="${esc(p.id)}" title="Delete this pack and its labs">✕ Remove</button>`}</td></tr>`).join("")}</table>` : ""}`;
    wire();
    const file = $(".impfile", box), url = $(".impurl", box), go = $(".impgo", box);
    const ready = () => go.disabled = !(file.files.length || url.value.trim());
    file.onchange = () => { if (file.files.length) url.value = ""; ready(); };
    url.oninput = () => { if (url.value.trim()) file.value = ""; ready(); };
    $(".impcancel", box).onclick = close;
    go.onclick = async () => {
      go.disabled = true; go.textContent = "Reading…";
      try {
        let body;
        if (file.files.length) {
          const buf = new Uint8Array(await file.files[0].arrayBuffer());
          let bin = ""; for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode(...buf.subarray(i, i + 0x8000));
          body = {data: btoa(bin)};
        } else body = {url: url.value.trim()};
        review(await post("/packs/import", body));
      } catch (e) { start(e.message); }
    };
    $$(".impdel", box).forEach(b => b.onclick = async () => {
      if (!confirm(`Remove the pack "${b.dataset.id}" and its labs? Progress on them is kept, but the labs are deleted from this machine.`)) return;
      try { await post(`/packs/${encodeURIComponent(b.dataset.id)}/delete`); await loadNav(); start(); } catch (e) { start(e.message); }
    });
  };
  const review = r => {
    staged = r;
    const asks = Object.entries(r.asks), probs = Object.entries(r.problems);
    const clash = r.exists || r.reserved;
    box.innerHTML = head(`Import “${r.title}”`) + `
      <p><b>${r.labs.length} lab${r.labs.length === 1 ? "" : "s"}</b> in pack <code>${esc(r.id)}</code>${r.version ? `, version ${esc(r.version)}` : ""}${r.license ? `, license ${esc(r.license)}` : ""}.</p>
      <ul class="implabs">${r.labs.map(l => `<li>${esc(l.title)} <span class="muted">${esc(l.id)} · ${l.nodes} node${l.nodes === 1 ? "" : "s"}</span></li>`).join("")}</ul>
      <p class="muted">⚠ A lab runs its own scripts and commands on its nodes (${r.scripts} script${r.scripts === 1 ? "" : "s"} here). Import labs only from people you trust.</p>
      ${probs.length ? `<details class="impprob"><summary>${probs.length} lab${probs.length === 1 ? " has" : "s have"} problems (labctl validate)</summary><ul>${probs.map(([id, ps]) => ps.map(x => `<li><b>${esc(id)}</b>: ${esc(x)}</li>`).join("")).join("")}</ul></details>` : ""}
      ${asks.length ? `<div class="impasks"><b>It asks for settings that reach outside its own containers:</b><ul>${asks.map(([id, xs]) => xs.map(x => `<li><b>${esc(id)}</b>: <code>${esc(x)}</code></li>`).join("")).join("")}</ul>
        <label><input type="checkbox" class="impallow"> I trust whoever made this pack with these settings</label></div>` : ""}
      ${clash ? `<div class="impclash">${r.reserved ? `<b>my</b> is the name of your own labs' pack.` : `A pack called <b>${esc(r.id)}</b> is already installed.`}
        <label>Install as <input class="impas" value="${esc(r.id + "2")}" size="16" spellcheck="false"></label>
        ${r.exists && !r.reserved ? `<label><input type="checkbox" class="imprep"> or replace the installed one</label>` : ""}</div>` : ""}
      <div class="qfoot"><button class="impback">◀ Back</button><span class="spacer"></span><button class="impcancel">Cancel</button><button class="primary impok">Import</button></div>`;
    wire();
    const ok = $(".impok", box), allow = $(".impallow", box), rep = $(".imprep", box), as = $(".impas", box);
    const ready = () => { ok.disabled = !!(allow && !allow.checked); if (as) as.disabled = !!(rep && rep.checked); };
    [allow, rep].forEach(x => x && (x.onchange = ready)); ready();
    $(".impcancel", box).onclick = close;
    $(".impback", box).onclick = () => { post(`/packs/import/${r.token}/discard`).catch(() => {}); start(); };
    ok.onclick = async () => {
      ok.disabled = true; ok.textContent = "Importing…";
      try {
        const done = await post(`/packs/import/${r.token}`, {allow: !!(allow && allow.checked), replace: !!(rep && rep.checked),
          as: as && !(rep && rep.checked) ? as.value.trim() : null});
        staged = null;
        await loadNav();
        box.innerHTML = head("Imported") + `<p>✓ <b>${esc(r.title)}</b> is installed as pack <code>${esc(done.id)}</code>: ${done.labs.length} lab${done.labs.length === 1 ? "" : "s"}, in the lab list after the course.</p>
          <div class="qfoot"><span class="spacer"></span><button class="impcancel">Close</button>${done.labs.length ? `<a class="btn primary" href="#${esc(done.labs[0])}">Open the first lab ▶</a>` : ""}</div>`;
        wire(); $(".impcancel", box).onclick = close; const a = $("a.btn.primary", box); if (a) a.onclick = close;
      } catch (e) { ok.disabled = false; ok.textContent = "Import"; alert(e.message); }
    };
  };
  start();
}

// Other labs running when this one starts: stop them (the old default) or keep them alongside.
// Returns "stop", "keep", or null for cancel.
const labName = n => KNOWN_LABS.get(n) || ((LABS.find(l => l.series && l.series.id === n) || {}).series || {}).title || n;
const fmtMB = mb => mb >= 1024 ? `${(mb / 1024).toFixed(1)} GB` : `${Math.round(mb)} MB`;
async function othersChoice(target) {
  // other labs stop only when the learner says so (#501): if the check fails, ask rather than stop them
  let h; try { h = await api(`/host?lab=${encodeURIComponent(target.id)}`); } catch {
    return choose("Couldn't check the VM", `<p>PYITE couldn't see which labs are running or how much memory is free.</p><p>Start this lab alongside whatever is running? It may start slowly or fail if memory is short.</p>`,
      [{label: "Cancel", value: null, primary: true}, {label: "Start anyway", value: "keep"}]);
  }
  const mine = target.series ? target.series.id : target.id;
  const others = h.running.filter(n => n !== mine);
  if (h.size) VM_SIZE = h.size;
  // a lab above this VM's size: say so first (Start anyway always works)
  const sized = !h.running.includes(mine) && tooBig(LABS.find(x => x.id === target.id));
  if (sized && !await sizeOk(LABS.find(x => x.id === target.id))) return null;
  if (sized && !others.length) return "stop";
  const gb = mb => (mb / 1024).toFixed(1), one = others.length === 1;
  // will it fit? the estimate is the lab's measured peak, else measured footprints per image; keep 0.5 GB spare
  const need = h.need_mb || 0, free = h.mem_free_mb;
  const fits = free == null || !need || need + 512 <= free;
  const needLine = need && free != null ? `This lab needs about <b>${fmtMB(need)}</b>; the VM has ${fmtMB(free)} free of ${gb(h.mem_total_mb)} GB.` : "";
  if (!others.length) {
    if (fits) return "stop";
    return choose("Not enough memory", `<p class="warnmem">⚠ ${needLine}</p><p>It may fail to start or run slowly. Stop something else first (see the resource meter at the top right), or start it anyway.</p>`,
      [{label: "Cancel", value: null, primary: true}, {label: "Start anyway", value: "stop"}]);
  }
  return choose("Other labs are running", `<p>${one ? "This lab is" : "These labs are"} running in the VM:</p>
    <ul class="qrev">${others.map(n => `<li><b>${esc(labName(n))}</b> <span class="muted">${esc(n)}</span></li>`).join("")}</ul>
    <p>Stop ${one ? "it" : "them"} first, or keep ${one ? "it" : "them"} running alongside?</p>
    ${needLine ? `<p class="${fits ? "muted" : "warnmem"}">${fits ? "" : "⚠ "}${needLine}${fits ? " It fits alongside." : ` Keeping ${one ? "it" : "them"} running probably won't leave enough: stop ${one ? "it" : "them"} first.`}</p>`
      : free != null ? `<p class="muted">The VM has ${gb(free)} GB of ${gb(h.mem_total_mb)} GB free.</p>` : ""}`,
    [{label: "Cancel", value: null}, {label: "Keep running", value: "keep", title: fits ? "Start this lab alongside the others" : "Probably not enough memory for both"},
     {label: `Stop ${one ? "it" : "them"} and start`, value: "stop", primary: true}]);
}

// ---------------------------------------------------------------- resource meter
// A header meter shows CPU (30 s average) and memory as two stacked bars, amber from 75 %, red from 90 %.
// Click it for the totals and each running lab (an agent's too), which expands to its nodes.
const RES = {data: null, open: new Set(), pop: null, timer: null};
const resBar = (pct, n = 10) => { const k = Math.max(0, Math.min(n, Math.round(pct / 100 * n))); return "▮".repeat(k) + "▯".repeat(n - k); };
const resLevel = pct => pct >= 90 ? "red" : pct >= 75 ? "amber" : "ok";
async function resTick() {
  try { RES.data = await api("/resources"); } catch { return; }
  if (RES.data.size && RES.data.size !== VM_SIZE) { VM_SIZE = RES.data.size; if (LABS.length) renderNav(); sizePill(); }
  drawResPill(); if (RES.pop) drawResPop();
}
function drawResPill() {
  const b = $("#resPill"), d = RES.data; if (!b) return;
  // two stacked bars, CPU (30 s average) on top and memory below, each coloured by its own level;
  // the pill's outline takes the worst of them, and of disk once that reaches amber
  const bar = (k, pct) => `<span class="rk">${k}</span><span class="rt"><i class="${pct == null ? "" : resLevel(pct)}" style="width:${Math.max(0, Math.min(100, pct || 0))}%"></i></span><span class="rp">${pct == null ? "…" : `${Math.round(pct)}%`}</span>`;
  if (!d || d.pending) { b.innerHTML = bar("CPU", null) + bar("MEM", null); b.className = "respill"; b.title = "VM resources: measuring…"; return; }
  const worst = Math.max(d.pct.mem, d.pct.cpu, d.pct.disk >= 75 ? d.pct.disk : 0);
  b.className = `respill ${resLevel(worst)}`;
  b.innerHTML = bar("CPU", d.pct.cpu) + bar("MEM", d.pct.mem);
  b.title = `VM: CPU ${d.pct.cpu}% (30 s) · memory ${d.pct.mem}% · disk ${d.pct.disk}%${d.pct.disk >= 75 ? " (disk is high: it colors the outline)" : ""}. Click for details.`;
}
function drawResPop() {
  const d = RES.data, el = RES.pop; if (!el) return;
  if (!d || d.pending) { el.innerHTML = `<div class="muted">Measuring…</div>`; return; }
  const row = (label, pct, text) => `<div class="rrow"><span class="rl">${label}</span><span class="rbar ${resLevel(pct)}">${resBar(pct)}</span><span class="rv">${text}</span></div>`;
  const labs = d.labs.map(L => {
    const open = RES.open.has(L.id);
    return `<div class="rlab" data-id="${esc(L.id)}"><span class="caret">${open ? "▾" : "▸"}</span><span class="rn" title="${esc(L.id)}">${esc(labName(L.id))}</span>
      <span class="rv">${fmtMB(L.mem_mb)}</span><span class="rv">${L.cpu.toFixed(1)}%</span><button class="rstop" title="Stop this lab">Stop</button></div>`
      + (open ? `<div class="rnodes">${L.nodes.map(n => `<span title="${esc(n.kind)}">${esc(n.node)} <b>${fmtMB(n.mem_mb)}</b>${n.cpu >= 1 ? ` ${n.cpu.toFixed(0)}%` : ""}</span>`).join("")}</div>` : "");
  }).join("");
  el.innerHTML = `<div class="rhead"><b>VM resources</b><span class="muted" title="${d.size ? `This VM is size ${d.size} (docs/MACHINE_SIZES.md)` : ""}">${d.size ? `${d.size} · ` : ""}${d.ncpu} CPUs · ${(d.mem.total_mb / 1024).toFixed(0)} GB</span></div>
    ${row("Memory", d.pct.mem, `${fmtMB(d.mem.used_mb)} of ${fmtMB(d.mem.total_mb)}`)}
    ${row("CPU", d.pct.cpu, `${d.pct.cpu}% <span class="muted">(30 s)</span>`)}
    ${row("Disk", d.pct.disk, `${d.disk.used_gb} of ${d.disk.total_gb} GB`)}
    <div class="rsub"><span>Running labs</span><span class="rv">memory</span><span class="rv">CPU</span><span class="rstop-sp"></span></div>
    ${labs || `<div class="muted">No labs running.</div>`}
    <div class="rlab self"><span class="caret"></span><span class="rn" title="The UI server, packet captures and Edgeshark">PYITE itself</span><span class="rv">${fmtMB(d.pyite_mb)}</span><span class="rv"></span><span class="rstop-sp"></span></div>
    <div class="muted rfoot">The meter at the top shows CPU (top bar) and memory (bottom bar); its outline turns amber or red with the highest of them, disk included once it reaches 75 %. Amber from 75 %, red from 90 %. Labs started by agents show here too. To give the VM more room, rerun the set-up with a bigger size: <code>./vm/up.sh --size L</code> (S M L XL XXL).</div>`;
  el.querySelectorAll(".rlab[data-id]").forEach(r => r.onclick = e => {
    const id = r.dataset.id;
    if (e.target.closest(".rstop")) return resStop(id);
    RES.open.has(id) ? RES.open.delete(id) : RES.open.add(id); drawResPop();
  });
}
async function resStop(id) {
  const ok = await choose(`Stop ${labName(id)}?`, `<p>Every node in <b>${esc(labName(id))}</b> <span class="muted">${esc(id)}</span> is removed, with any changes made in it. If an agent or another learner is using it, their work there stops too.</p>`,
    [{label: "Cancel", value: null}, {label: "Stop it", value: true, primary: true}]);
  if (!ok) return;
  try { await post(`/labs/${encodeURIComponent(id)}/stop`, {}); } catch (e) { return alert(e.message); }
  setTimeout(() => { resTick(); if (lab) updateState(); }, 4000);
}
function toggleResPop() {
  if (RES.pop) { RES.pop.remove(); RES.pop = null; return; }
  const r = $("#resPill").getBoundingClientRect();
  RES.pop = document.createElement("div"); RES.pop.className = "respop";
  RES.pop.style.top = `${r.bottom + 6}px`; RES.pop.style.right = `${Math.max(8, window.innerWidth - r.right)}px`;
  document.body.appendChild(RES.pop);
  drawResPop(); resTick();
}
document.addEventListener("mousedown", e => {
  if (RES.pop && !e.target.closest(".respop, #resPill, .qover")) { RES.pop.remove(); RES.pop = null; }
});
document.addEventListener("keydown", e => { if (e.key === "Escape" && RES.pop && !document.querySelector(".qover")) { RES.pop.remove(); RES.pop = null; } });
$("#resPill").onclick = toggleResPop;
resTick();
// every 5 s while the breakdown is open, else every 10 s
(function resLoop() { RES.timer = setTimeout(() => { resTick().finally(resLoop); }, RES.pop ? 5000 : 10000); })();
// Stop gives feedback from the click until the server confirms the lab is down: "Stopping…" with a
// spinner, then "Stopped ✓" for a few seconds, then the button goes inactive like any stopped lab's.
let STOPPING = null;   // lab id whose stop was clicked and isn't confirmed down yet
let STOPPED_AT = 0;    // when the last stop was confirmed, for the brief "Stopped ✓"
function stopButton(d, busy) {
  const b = $("#btnStop"), up = d.running || (d.series && d.topo_up);
  const failed = d.job && d.job.action === "stop" && d.job.state === "error";
  if (STOPPING === lab.id && (failed || (!up && !busy))) {     // confirmed down (or the stop failed)
    STOPPING = null; if (!failed) STOPPED_AT = Date.now();
    setTimeout(() => updateState(), 3100);                      // come back to drop the "Stopped ✓"
  }
  const stopping = STOPPING === lab.id || (busy && d.job.action === "stop");
  const justStopped = !up && Date.now() - STOPPED_AT < 3000;
  b.textContent = stopping ? "Stopping…" : justStopped ? "Stopped ✓" : "Stop";
  b.classList.toggle("pending", stopping);
  b.classList.toggle("okflash", justStopped);
  b.disabled = stopping || busy || !up;
  b.title = stopping ? "Destroying the lab's containers; this takes a few seconds"
    : !d.running && d.series && d.topo_up ? `Stop the series (it's running at lab ${d.series_at || "?"})` : "";
}

async function act(action, body) {
  if (action === "start") {
    const others = await othersChoice(lab); if (!others) return;
    body = {...body, others};
  }
  if (action === "stop") {   // feedback right away, before the server answers
    STOPPING = lab.id; const b = $("#btnStop");
    b.textContent = "Stopping…"; b.classList.add("pending"); b.disabled = true;
  }
  try { await post(`/labs/${lab.id}/${action}`, withProfile(body)); }
  catch (e) { if (action === "stop") STOPPING = null; alert(e.message); }
  if (action === "start") { await loadProgress(); refreshProgressViews(); }
  updateState();
}
$("#btnStart").onclick = () => act("start");
$("#btnStartSolved").onclick = () => act("start", {solved: true});
$("#btnStop").onclick = () => act("stop");
$("#btnReset").onclick = () => confirm(lab.series && lab.series.step > 1
  ? `Reset to the start of this lab? The topology is redeployed and labs 1–${lab.series.step - 1} of the series are reapplied. Every change you made is lost.`
  : "Reset this lab? The topology is redeployed from scratch. Every change you made is lost.") && act("reset");
$("#btnSolve").onclick = async () => {
  try { const r = await post(`/labs/${lab.id}/solve`, withProfile()); await loadProgress(); refreshProgressViews(); alert(r.map(x => `${x.node}: ${x.rc === 0 ? "applied" : "error\n" + x.out}`).join("\n")); }
  catch (e) { alert(e.message); }
};

// =====================================================================================
// IPAM panel: allocated prefixes from the lab plan, merged with live addresses when running
// =====================================================================================
components.ipam = (params, el) => {
  el.innerHTML = `<div class="panel"><div class="row"><b>IPAM</b><span class="muted src"></span><span class="spacer" style="flex:1"></span>
    <input class="q" placeholder="filter" size="12"><button class="icon re" aria-label="Reload the prefixes" data-tip>↻</button></div><div class="tbl"></div></div>`;
  const load = async () => {
    $(".tbl", el).innerHTML = '<div class="muted">loading…</div>';
    try { render(await api(`/labs/${lab.id}/ipam`)); } catch (e) { $(".tbl", el).textContent = e.message; }
  };
  let rows = [];
  const render = r => {
    rows = r || rows;
    const q = $(".q", el).value.toLowerCase();
    $(".src", el).textContent = lab.running ? "plan + live addresses" : "plan (start the lab to see live addresses)";
    const shown = rows.filter(e => !q || JSON.stringify(e).toLowerCase().includes(q));
    $(".tbl", el).innerHTML = shown.length ? ipamTable(shown) : '<div class="empty">No prefixes allocated. Labs built with an Addressed, IS-IS or eBGP starter list their allocations here.</div>';
    $$("tr[data-i]", el).forEach(tr => tr.onclick = () => {
      $$("tr.sel", el).forEach(x => x.classList.remove("sel")); tr.classList.add("sel");
      highlightIpam(shown[+tr.dataset.i]);
    });
  };
  $(".re", el).onclick = load;
  $(".q", el).oninput = () => render();
  load();
};
function ipamTable(rows) {
  return `<table class="hops ipam"><tr><th>Prefix</th><th>Use</th><th>Description</th><th>Assigned</th></tr>` + rows.map((e, i) =>
    `<tr data-i="${i}"><td><code>${esc(e.prefix)}</code></td><td><span class="use ${esc(e.use)}">${esc(e.use)}</span></td>
     <td>${esc(e.description)}${e.source === "live" ? ' <span class="pill" title="configured on a node but not in the lab plan">unplanned</span>' : ""}</td>
     <td>${(e.hosts || []).map(h => `<div><code>${esc(h.ip)}</code> <span class="muted">${esc(h.node)} ${esc(h.iface)}</span>${
       e.source !== "plan" && h.live === false ? ' <span class="pill" title="planned but not configured on the node">not configured</span>' : ""}</div>`).join("")}</td></tr>`).join("") + "</table>";
}
function highlightIpam(e) {
  if (!cy) return;
  cy.elements().removeClass("path");
  const nodes = new Set((e.hosts || []).map(h => h.node));
  nodes.forEach(n => cy.$id(n).addClass("path"));
  const ifs = new Set((e.hosts || []).map(h => h.node + ":" + h.iface));
  cy.edges(".link").forEach(ed => {
    const d = ed.data();
    if (ifs.has(ed.source().id() + ":" + d.sl) && ifs.has(ed.target().id() + ":" + d.tl)) ed.addClass("path");
  });
}

// =====================================================================================
// Topology panel
// =====================================================================================
components.topology = (params, el, api) => {
  topoEl = el;
  el.innerHTML = `<div class="panel flush"><div class="topo">
      <div class="cy"></div>
      <div class="float flowbox"></div>
      <div class="float toolbar">
        <button class="layersBtn" title="Choose what the topology shows">Layers ▾</button>
        <div class="menu layers" hidden>${layersMenuHtml()}</div>
        <button class="clearSel" style="display:none">Clear selection</button>
      </div>
      <div class="hint"></div>
      <div class="float vlegend" hidden></div>
      <div class="float legend"></div><div class="cytip" hidden></div>
    </div></div>`;
  const lm = $(".layers", el);
  $(".layersBtn", el).onclick = e => { e.stopPropagation(); lm.hidden = !lm.hidden; };
  el.ownerDocument.addEventListener("click", e => { if (!e.composedPath().includes(lm)) lm.hidden = true; });
  lm.addEventListener("change", e => {
    const i = e.target, before = {...LAYERS, peer: {...LAYERS.peer}};
    if (i.name === "links") LAYERS.links = i.value;
    else if (i.dataset.peer) LAYERS.peer[i.dataset.peer] = i.checked;
    else if (i.dataset.k) LAYERS[i.dataset.k] = i.checked;
    saveLayers();
    if (before.links !== LAYERS.links) { prevCounters = null; if (LAYERS.links !== "flows") $(".flowbox", el).style.display = "none"; applyVlans(); }
    if (before.cp !== LAYERS.cp) drawFlows();
    PEERS.prev = {}; clearPeers(); if (showPeers() && PEERS.last) drawPeers(PEERS.last);   // redraw now, not on the next (slow) poll
    applyIfNames(); overlayTick();
  });
  $(".clearSel", el).onclick = clearSelection;
  // Draw once the panel has a real size (it may start in a background tab or a hidden window), then refit on resize.
  // Cytoscape binds its mouse handlers to the window it was created in, so when the panel moves to a pop-out
  // window (or back) the graph is rebuilt there; otherwise it would ignore every click.
  const box = $(".cy", el);
  let drawnIn = null, ro = null;
  const watch = () => {
    if (ro) ro.disconnect();
    const W = box.ownerDocument.defaultView || window;
    ro = new W.ResizeObserver(fit);
    ro.observe(box);
  };
  const fit = () => {
    if (!box.clientWidth || !box.clientHeight) return;
    if (drawnIn !== box.ownerDocument || !cy || cy.container() !== box) {
      if (drawnIn && drawnIn !== box.ownerDocument) watch();
      drawnIn = box.ownerDocument; drawGraph(box); prevCounters = null; overlayTick();
      return;
    }
    cy.resize(); cy.fit(cy.nodes().not(LBL_ITEMS), 50); placeFlowbox();
  };
  watch();
  const moved = api && api.onDidLocationChange ? api.onDidLocationChange(() => setTimeout(() => { watch(); fit(); }, 50)) : null;
  return {
    resize: fit,
    dispose: () => {
      ro.disconnect(); if (moved) moved.dispose();
      if (topoEl === el) topoEl = null;
      if (cy && cy.container() && el.contains(cy.container())) { cy.destroy(); cy = null; }
    },
  };
};
// The topology's own controls, found inside the panel so they work in a pop-out window too
const T = sel => topoEl && (topoEl.querySelector(sel) || document.querySelector(`#vmain .vlent ${sel}`));   // Play's video mode borrows the map
// ---------------------------------------------------------------- topology layers (what the graph shows)
// One menu, each layer chosen on its own and remembered in this browser. "links" colours the links, so its
// choices are exclusive; everything else stacks.
const LAYERS_KEY = "pyite.layers";
const LAYERS_DEFAULT = {links: "flows", cp: false, ifnames: true, peer: {ospf: true, ospf6: true, isis: true, bgp: true, ldp: true,
  msdp: true, pim: true, bfd: true, lacp: true, vrrp: true, ptp: true, ntp: true}};
const LAYERS = (() => { try { const v = JSON.parse(localStorage.getItem(LAYERS_KEY) || "{}");
  return {...LAYERS_DEFAULT, ...v, peer: {...LAYERS_DEFAULT.peer, ...(v.peer || {})}}; } catch { return structuredClone(LAYERS_DEFAULT); } })();
const saveLayers = () => { try { localStorage.setItem(LAYERS_KEY, JSON.stringify(LAYERS)); } catch {} };
function layersMenuHtml() {
  const radio = (v, t, tip) => `<label class="item" title="${tip}"><input type="radio" name="links" value="${v}"${LAYERS.links === v ? " checked" : ""}> ${t}</label>`;
  const box = (attr, on, t, tip) => `<label class="item" title="${tip}"><input type="checkbox" ${attr}${on ? " checked" : ""}> ${t}</label>`;
  return `<div class="hdr">Links show</div>
    ${radio("flows", "Traffic flows", "Animated lanes for the traffic crossing each link")}
    ${radio("load", "Link load", "Link width and dash speed follow the packet rate")}
    ${radio("vlans", "VLANs", "Color switch ports and links by VLAN")}
    ${radio("off", "Nothing", "Plain links")}
    ${box('data-k="cp"', LAYERS.cp, "Control-plane flows too", "Include routing-protocol, LLDP and ARP/ND flows")}
    <div class="sep"></div><div class="hdr">Peering (live)</div>
    <div class="seg">${box('data-peer="ospf"', LAYERS.peer.ospf, "OSPF", "Each router's OSPF neighbor states and its own DR/BDR role on the link")}
    ${box('data-peer="ospf6"', LAYERS.peer.ospf6, "OSPFv3", "Each router's OSPFv3 (IPv6) neighbor states, with the neighbor's DR/BDR role")}
    ${box('data-peer="bgp"', LAYERS.peer.bgp, "BGP", "BGP session state on each router")}</div>
    <div class="seg">${box('data-peer="isis"', LAYERS.peer.isis, "IS-IS", "Each router's IS-IS adjacencies, with their level (L1 or L2)")}
    ${box('data-peer="ldp"', LAYERS.peer.ldp, "LDP", "LDP sessions: on the link to a directly connected router, or a line of their own (targeted LDP)")}
    ${box('data-peer="msdp"', LAYERS.peer.msdp, "MSDP", "MSDP sessions between rendezvous points")}</div>
    <div class="seg">${box('data-peer="pim"', LAYERS.peer.pim, "PIM", "PIM neighbors on each router interface")}
    ${box('data-peer="bfd"', LAYERS.peer.bfd, "BFD", "BFD sessions: the fast failure detector under OSPF, IS-IS or BGP")}
    ${box('data-peer="lacp"', LAYERS.peer.lacp, "LACP", "LACP on each member port of a link aggregation (bond or LAG)")}</div>
    <div class="sep"></div><div class="hdr">Redundancy and timing (live)</div>
    <div class="seg">${box('data-peer="vrrp"', LAYERS.peer.vrrp, "VRRP", "Each router's VRRP role (Master or Backup) on the LAN, with the VRID")}
    ${box('data-peer="ptp"', LAYERS.peer.ptp, "PTP", "Each PTP port's state, and a follower's offset from its master")}
    ${box('data-peer="ntp"', LAYERS.peer.ntp, "NTP", "A line from each NTP client to its server, with each end's stratum")}</div>
    <div class="sep"></div><div class="hdr">Labels</div>
    ${box('data-k="ifnames"', LAYERS.ifnames, "Interface names", "Port names at each end of a link")}
    ${box('data-k="legend"', LAYERS.legend === true, "Legend", "A key to every color, dot and line this lab's diagram can show")}`;
}
const ovlMode = () => LAYERS.links;
const showCp = () => LAYERS.cp;
const showPeers = () => Object.values(LAYERS.peer).some(Boolean);
const applyIfNames = () => {
  if (!cy) return;
  const was = cy.edges(".link.hideif").length;
  cy.edges(".link").toggleClass("hideif", !LAYERS.ifnames);
  if (cy.edges(".link.hideif").length !== was) placeAll();   // port names on or off: the other labels can use their room
};

// Graph styles read theme colors and the UI size at call time, so a Display change can re-apply them.
function graphStyle() {
  const s = S();
  return [
      {selector: "node", style: {"shape": "round-rectangle", "width": 34 * s, "height": 22 * s, "background-color": css("--frr"),
        "label": "data(label)", "color": css("--ink"), "text-valign": "bottom", "text-halign": "center", "text-margin-y": 4 * s,
        "font-size": 10 * s, "font-weight": 600, "text-wrap": "wrap", "line-height": 1.15, "border-width": 0,
        "text-background-color": css("--graph-bg"), "text-background-opacity": 0.85, "text-background-padding": 1}},
      {selector: 'node[kind="srl"]', style: {"background-color": css("--srl")}},
      {selector: 'node[kind="host"]', style: {"background-color": css("--host"), "shape": "ellipse", "width": 20 * s, "height": 20 * s}},
      // the test node (security track): red, a little bigger, so it's never mistaken for a user's host
      {selector: 'node[role="tester"]', style: {"background-color": css("--defense"), "shape": "diamond", "width": 26 * s, "height": 26 * s, "color": css("--defense")}},
      // a node's name and description go on the side its links don't use (placeLabels), so they never
      // sit on the STP dots, port names or peering chips at the node's end of a link
      {selector: "node.lbl-top", style: {"text-valign": "top", "text-margin-y": -4 * s}},
      {selector: "node.lbl-right", style: {"text-valign": "center", "text-halign": "right", "text-margin-x": 6 * s, "text-margin-y": 0, "text-justification": "left"}},
      {selector: "node.lbl-left", style: {"text-valign": "center", "text-halign": "left", "text-margin-x": -6 * s, "text-margin-y": 0, "text-justification": "right"}},
      {selector: "node:selected", style: {"border-width": 3, "border-color": css("--accent")}},
      {selector: "edge.link", style: {"width": 2.5 * s, "line-color": css("--edge"), "curve-style": "bezier",
        "source-label": "data(sl)", "target-label": "data(tl)", "source-text-offset": 36 * s, "target-text-offset": 36 * s,
        "font-size": 9 * s, "color": css("--muted"), "text-background-color": css("--graph-bg"), "text-background-opacity": 1, "text-background-padding": 1}},
      {selector: "edge.link.up", style: {"line-color": css("--ok")}},
      // switch port states (ICD §8.9): a dot at the switch end, coloured by STP state
      {selector: "edge.link[sp]", style: {"source-arrow-shape": "circle", "source-arrow-color": "data(sp)", "arrow-scale": 1.1}},
      {selector: "edge.link[tp]", style: {"target-arrow-shape": "circle", "target-arrow-color": "data(tp)", "arrow-scale": 1.1}},
      {selector: "edge.link.stpblock", style: {"line-style": "dotted", "line-color": css("--warn")}},
      {selector: "edge.link.stppulse", style: {"width": 7 * s, "line-color": css("--accent")}},
      {selector: "node.stproot", style: {"border-width": 3, "border-color": "#f2b705"}},
      {selector: "edge.link.vlan", style: {"line-color": "data(vc)", "width": 4 * s}},
      {selector: "edge.link.vtrunk", style: {"line-fill": "linear-gradient", "line-gradient-stop-colors": "data(vstops)",
        "line-gradient-stop-positions": "data(vpos)", "width": 6 * s, "label": "data(vlabel)", "font-size": 10 * s, "color": css("--ink"),
        "text-rotation": "autorotate", "text-margin-y": -10 * s, "text-background-color": css("--graph-bg"), "text-background-opacity": 0.9}},
      {selector: "node.flooding", style: {"border-width": 4, "border-color": css("--warn"), "border-style": "dashed",
        "label": n => `${n.data("label")}\n⇶ flooding`, "text-wrap": "wrap"}},
      {selector: "edge.link.down", style: {"line-color": css("--bad"), "line-style": "dashed"}},
      {selector: "edge.link.load", style: {"line-color": css("--flow"), "line-style": "dashed", "line-dash-pattern": [8, 6],
        "label": "data(rate)", "font-size": 10 * s, "color": css("--ink"), "text-rotation": "autorotate", "width": "data(w)"}},
      {selector: "edge.link.load.fwd", style: {"target-arrow-shape": "triangle", "target-arrow-color": css("--flow")}},
      {selector: "edge.link.load.rev", style: {"source-arrow-shape": "triangle", "source-arrow-color": css("--flow")}},
      {selector: "edge.link.path", style: {"line-color": css("--accent"), "width": 5 * s}},
      // only edges that carry a hop number get the label (Gitea #121: a data(hop) mapping on edges without it warns)
      {selector: "edge.link.path[hop]", style: {"label": "data(hop)", "font-size": 10.5 * s,
        "font-weight": 600, "color": css("--accent"), "text-rotation": "autorotate", "text-margin-y": -10 * s,
        "text-background-color": css("--graph-bg"), "text-background-opacity": 0.9}},
      {selector: "node.path", style: {"border-width": 3, "border-color": css("--accent")}},
      {selector: "node.playfocus", style: {"border-width": 4, "border-color": css("--accent"), "underlay-color": css("--accent"), "underlay-opacity": 0.18, "underlay-padding": 8}},
      {selector: "edge.lane", style: {"curve-style": "unbundled-bezier", "control-point-distances": "data(off)",
        "control-point-weights": 0.5, "width": "data(w)", "line-color": "data(color)", "line-style": "dashed",
        "line-dash-pattern": [6, 4], "target-arrow-shape": "triangle", "target-arrow-color": "data(color)",
        "arrow-scale": 0.8, "events": "no", "opacity": 0.95}},
      {selector: "edge.lane.dim", style: {"opacity": 0.12}},
      // live peering state: a chip at each router's end of a link, coloured by the worst state on it
      {selector: "node.peerchip", style: {"shape": "round-rectangle", "width": "label", "height": "label", "padding": 3 * s,
        "label": "data(label)", "font-size": 8.5 * s, "font-weight": 700, "color": "#fff", "text-valign": "center", "text-halign": "center",
        "text-margin-y": 0, "text-background-opacity": 0, "text-wrap": "wrap", "line-height": 1.2, "background-color": css("--muted"), "border-width": 0, "events": "no", "z-index": 60}},
      {selector: "node.peerchip.up", style: {"background-color": css("--ok")}},
      {selector: "node.peerchip.steady", style: {"background-color": css("--accent")}},
      {selector: "node.peerchip.progress", style: {"background-color": css("--warn")}},
      {selector: "node.peerchip.simhid", style: {"display": "none"}},   // a step card's chip is on this port (placeAll)
      {selector: "node.peerchip.flash", style: {"border-width": 3 * s, "border-color": css("--ink"), "underlay-color": css("--warn"), "underlay-opacity": 0.35, "underlay-padding": 6 * s}},
      {selector: "edge.sess", style: {"curve-style": "unbundled-bezier", "control-point-distances": e => e.data("bow") ?? 40 * s, "control-point-weights": 0.5,
        "width": 2 * s, "line-style": "dashed", "line-dash-pattern": [3, 4], "line-color": css("--muted"), "events": "no",
        "source-label": "data(sl)", "target-label": "data(tl)", "source-text-offset": 30 * s, "target-text-offset": 30 * s,
        "font-size": 8.5 * s, "font-weight": 700, "color": css("--ink"), "text-background-color": css("--graph-bg"), "text-background-opacity": 0.9}},
      {selector: "edge.sess.up", style: {"line-color": css("--ok")}},
      {selector: "edge.sess.progress", style: {"line-color": css("--warn")}},
      {selector: "edge.link.hideif", style: {"source-label": "", "target-label": ""}},
      {selector: "edge.link:selected", style: {"width": 5 * s, "line-color": css("--accent")}},
      {selector: "node.pkt", style: {"shape": "ellipse", "width": 11 * s, "height": 11 * s, "background-color": "data(color)",
        "border-width": 2, "border-color": css("--graph-bg"), "label": "data(label)", "font-size": 10 * s, "font-weight": 700,
        "color": "data(color)", "text-valign": "top", "text-margin-y": -3 * s, "text-background-color": css("--graph-bg"),
        "text-background-opacity": 0.9, "text-background-padding": 1, "events": "no", "z-index": 55}},   // under the chips (60, 70): a stream of frames slides beneath them (#548)
      {selector: "node.pkt.underport", style: {"background-opacity": 0.15, "border-opacity": 0.15}},   // over a port name, which an edge label can't be drawn above (#548)
      ...(typeof simGraphStyle === "function" ? simGraphStyle(s) : []),   // step animations (sim.js)
  ];
}

function drawGraph(container) {
  if (!lab) return;
  const hasPos = lab.nodes.every(n => n.pos);
  const els = [
    ...lab.nodes.map(n => ({data: {id: n.id, label: labelRest(n.id, n.label) ? `${n.id}\n${labelRest(n.id, n.label)}` : n.id, kind: n.kind, ...(n.role ? {role: n.role} : {})},
      position: n.pos ? {x: n.pos[0], y: n.pos[1]} : undefined})),
    ...lab.links.map(l => ({data: {id: l.id, source: l.a, target: l.b, sl: l.a_if, tl: l.b_if}, classes: "link"})),
  ];
  if (cy) cy.destroy();
  cy = cytoscape({
    container, elements: els, wheelSensitivity: 0.3, minZoom: 0.3, maxZoom: 3,
    layout: hasPos ? {name: "preset", fit: true, padding: 50} : {name: "cose", animate: false, padding: 50, nodeRepulsion: 9000, idealEdgeLength: 150},
    style: graphStyle(),
  });
  cy.on("tap", "node", e => !e.target.hasClass("pkt") && !e.target.hasClass("peerchip") && openNode(e.target.id()));
  wireHover(); legendLast = null; drawLegend();
  cy.on("position", "node", e => { if (!e.target.is(LBL_ITEMS)) { placeLabels(); schedulePlace(); } });
  cy.on("position", "node.pkt", e => placeMoving(e.target));             // a frame's label and tag (placeMoving)
  cy.on("remove", "node.pkt", e => LBL.moving.delete(e.target.id()));
  cy.on("viewport", () => { if (!LBL.vq) { LBL.vq = true; requestAnimationFrame(() => { LBL.vq = false; placeFlowbox(); }); } });
  placeLabels(); placeAll();
  cy.on("tap", "edge.link", e => openCapture(e.target.id()));
  cy.on("cxttap", "edge.link", e => {
    const r = cy.container().getBoundingClientRect(), p = e.renderedPosition;
    linkMenu(r.left + p.x, r.top + p.y, e.target, cy.container().ownerDocument);
  });
  cy.on("cxttap", "node", e => {
    const r = cy.container().getBoundingClientRect(), p = e.renderedPosition;
    nodeMenu(r.left + p.x, r.top + p.y, e.target.id(), cy.container().ownerDocument);
  });
  updateState();
}

// ---------------------------------------------------------------- switches (ICD §8.9)
// Host nodes running a Linux bridge are switches. Their live state (STP port states and roles, VLANs,
// MAC table) comes from /switches: dots at each link's switch end, a crown on the root bridge, a pulse
// when a port changes state, and the Switch view in the node window.
let SWITCHES = {}, switchTimer = null, prevPortStates = {};
const switchViews = new Set();
const STP_COLORS = () => ({forwarding: css("--ok"), blocking: css("--warn"), listening: css("--accent"), learning: css("--accent"), disabled: css("--muted")});
function applySwitchStates(sw) {
  SWITCHES = sw || {};
  if (!cy) return;
  const colors = STP_COLORS(), changed = [];
  cy.edges(".link").forEach(e => { e.removeData("sp tp spn tpn"); e.removeClass("stpblock"); });
  cy.nodes().not(LBL_ITEMS).forEach(n => {
    const s = SWITCHES[n.id()]; n.toggleClass("stproot", !!s?.bridges?.some(b => b.stp && b.is_root));
    const base = n.data("label0") ?? n.data("label"); n.data("label0", base);
    n.data("label", n.hasClass("stproot") ? `👑 ${base}` : base);
  });
  for (const [node, s] of Object.entries(SWITCHES)) for (const b of s.bridges) for (const p of b.ports) {
    const l = lab.links.find(x => (x.a === node && x.a_if === p.ifname) || (x.b === node && x.b_if === p.ifname));
    if (!l) continue;
    const e = cy.getElementById(l.id); if (!e.length) continue;
    if (b.stp) e.data(l.a === node ? {sp: colors[p.state] || colors.disabled, spn: p.state} : {tp: colors[p.state] || colors.disabled, tpn: p.state});
    if (b.stp && p.state === "blocking") e.addClass("stpblock");
    const key = `${node}:${p.ifname}`;
    if (prevPortStates[key] && prevPortStates[key] !== p.state) changed.push(e);
    prevPortStates[key] = p.state;
  }
  for (const e of changed) { e.addClass("stppulse"); setTimeout(() => e.removeClass("stppulse"), 900); }
  applyVlans();
  switchViews.forEach(v => v());
  schedulePlace();   // a crown widens the root bridge's caption
}
// ---------------------------------------------------------------- legend and hover notes
// The legend lists everything this lab's diagram can show while it runs (node kinds, link states,
// paths, traffic, STP dots, VLANs, peering chips, step-card marks), whether or not it is drawn right
// now, so the key doesn't change under the learner. Sections a lab can never show are left out. ✕ folds it to a small
// button; Layers ▸ Legend does the same. Hovering a node or link explains that one thing.
let VLAN_LEGEND = "";
const KIND_KEY = {srl: ["SR Linux", "--srl", ""], frr: ["FRR", "--frr", ""], host: ["Host", "--host", "round"]};
const STP_WHY = {forwarding: "forwarding: passing traffic", blocking: "blocking: STP turned it off so the network has no loop",
  listening: "listening: STP is deciding (no traffic yet)", learning: "learning: filling the MAC table (no traffic yet)", disabled: "disabled"};
const sw = (color, cls = "") => `<i class="${cls}" style="background:${color}"></i>`;
const ln = (cls, color) => `<i class="ln ${cls}" style="border-color:${color}"></i>`;
function legendHtml() {
  if (!lab) return "";
  const rows = [], kinds = [...new Set(lab.nodes.map(n => n.kind))];
  const f = lab.features || {switches: [], vlans: false};
  const hasSwitches = f.switches.length > 0 || Object.keys(SWITCHES).length > 0;
  const hasRouters = lab.nodes.some(n => n.kind !== "host");
  rows.push(["Nodes", kinds.map(k => KIND_KEY[k] ? `<span>${sw(`var(${KIND_KEY[k][1]})`, KIND_KEY[k][2])}${KIND_KEY[k][0]}</span>` : `<span>${sw("var(--frr)")}${esc(k)}</span>`).join("")
    + (lab.nodes.some(n => n.role === "tester") ? `<span>${sw("var(--defense)", "diamond")}Test node</span>` : "")
    + (hasSwitches ? `<span>👑 STP root bridge</span>` : "")]);
  rows.push(["Links", `<span>${ln("", "var(--ok)")}up</span><span>${ln("dashed", "var(--bad)")}down</span>`
    + `<span>${ln("thick", "var(--accent)")}selected path</span>`
    + `<span>${ln("dashed", "var(--flow)")}▸ traffic flow (one lane each; Flows names them)</span>`
    + `<span>${ln("dashed", "var(--flow)")}▸ link load (faster = busier)</span>`]);
  if (hasSwitches) {
    const c = STP_COLORS();
    rows.push(["STP ports", `<span class="muted">dot at the switch's end:</span><span>${sw(c.forwarding, "round")}forwarding</span><span>${sw(c.blocking, "round")}blocking</span>`
      + `<span>${sw(c.learning, "round")}listening / learning</span><span>${sw(c.disabled, "round")}disabled</span>`
      + `<span>${ln("dotted", "var(--warn)")}blocked link</span>`]);
  }
  if (VLAN_LEGEND) rows.push(["VLANs", VLAN_LEGEND]);
  else if (f.vlans) rows.push(["VLANs", `<span class="muted">Layers ▸ VLANs: one color per VLAN on an access link; striped = trunk</span>`]);
  if (hasRouters) {
    const names = ["OSPF", f.ospf6 && "OSPFv3", f.isis && "IS-IS (L1/L2)", "BGP", f.ldp && "LDP", f.msdp && "MSDP", f.pim && "PIM",
      f.bfd && "BFD", f.lacp && "LACP"].filter(Boolean).join(", ");
    const far = ["iBGP", f.ldp && "targeted LDP", f.msdp && "MSDP"].filter(Boolean).join(", ");
    rows.push(["Peering", `<span class="muted">${names}: chip at each router's end:</span><span>${sw("var(--ok)")}up (Full, Established, Up, Bundled)</span>`
      + `<span>${sw("var(--accent)")}steady (e.g. 2-Way)</span><span>${sw("var(--warn)")}coming up</span><span>${sw("var(--muted)")}down</span>`
      + `<span>${ln("dashed", "var(--ok)")}session between routers that aren't neighbors (${far}), colored like the chips</span>`]);
  }
  if (f.vrrp) rows.push(["Redundancy", `<span class="muted">VRRP chip on the LAN end, with the VRID:</span><span>${sw("var(--ok)")}Master (owns the virtual IP)</span>`
    + `<span>${sw("var(--accent)")}Backup</span><span>${sw("var(--muted)")}Initialize</span>`]);
  if (f.ptp || f.ntp) rows.push(["Timing", (f.ptp ? `<span class="muted">PTP chip per port:</span><span>${sw("var(--ok)")}MASTER / SLAVE (with offset)</span>`
    + `<span>${sw("var(--accent)")}PASSIVE</span><span>${sw("var(--warn)")}LISTENING / UNCALIBRATED</span><span>${sw("var(--muted)")}FAULTY / DISABLED</span>` : "")
    + (f.ntp ? `<span>${ln("dashed", "var(--ok)")}NTP client → server (green = synced), sN = stratum at each end</span>` : "")]);
  if (SHOW_SPECS.length) rows.push(["Step card", `<span>${sw("var(--flow)", "round")}frame</span>`
    + `<span><b style="color:var(--bad)">✕</b> dropped (with why)</span><span>${ln("dotted", "var(--warn)")}blocked</span><span>${ln("dashed", "var(--bad)")}down</span>`]);
  return rows.map(([h, body]) => `<div class="lrow"><b>${h}</b><div>${body}</div></div>`).join("");
}
let legendLast = null;
function drawLegend() {
  const el = topoEl && $(".legend", topoEl); if (!el) return;
  // folded to its "ⓘ Legend" button until opened: listing everything the lab can show, it would cover
  // the diagram (user, 2026-11-30; Gitea #24). Opened, it is capped at a third of the panel and scrolls.
  const on = LAYERS.legend === true, html = on ? legendHtml() : "";
  const key = on + html; if (key === legendLast && el.firstChild) return; legendLast = key;
  el.classList.toggle("folded", !on);
  el.innerHTML = on ? `<div class="lhead"><b>Legend</b><button class="icon lx" aria-label="Hide the legend (Layers ▸ Legend brings it back)" data-tip>✕</button></div>${html}`
    : `<button class="icon lopen" title="Show what the colors, dots and lines mean">ⓘ Legend</button>`;
  const set = v => { LAYERS.legend = v; saveLayers(); legendLast = null; drawLegend();
    const box = topoEl && $('.menu.layers input[data-k="legend"]', topoEl); if (box) box.checked = v; };
  const x = $(".lx", el), o = $(".lopen", el);
  if (x) x.onclick = () => set(false);
  if (o) o.onclick = () => set(true);
}
setInterval(drawLegend, 1000);   // cheap: redrawn only when what it would show changes
function hoverNote(t) {
  if (t.isEdge() && t.hasClass("link")) {
    const l = lab.links.find(x => x.id === t.id()); if (!l) return "";
    const end = (n, i, st) => `<div><b>${esc(n)}</b> ${esc(i)}${st ? `: ${esc(STP_WHY[st] || st)}` : ""}</div>`;
    const v = t.data("vlabel") ? `<div class="muted">trunk: VLANs ${esc(t.data("vlabel"))}</div>` : t.hasClass("vlan") ? `<div class="muted">access link (one VLAN)</div>` : "";
    const state = t.hasClass("down") ? "down" : t.hasClass("stpblock") ? "blocked by STP" : t.hasClass("up") ? "up" : "";
    return `<div><b>Link</b>${state ? ` · ${state}` : ""}</div>${end(l.a, l.a_if, t.data("spn"))}${end(l.b, l.b_if, t.data("tpn"))}${v}`;
  }
  if (t.isNode() && t.hasClass("simdrop")) return `<b>Dropped here</b><div>${esc(String(t.data("label")).replace(/^✕\s*/, ""))}</div>`;
  if (t.isNode() && !t.hasClass("pkt") && !t.hasClass("peerchip") && !t.hasClass("simchip")) {
    const n = lab.nodes.find(x => x.id === t.id()); if (!n) return "";
    const kind = n.role === "tester" ? "test node (a host that runs the defense tests)"
      : n.kind === "host" && SWITCHES[n.id] ? "switch (a Linux bridge)" : (KIND_KEY[n.kind] || [n.kind])[0];
    return `<div><b>${esc(n.id)}</b> · ${esc(kind)}</div>${labelRest(n.id, n.label) ? `<div class="muted">${esc(labelRest(n.id, n.label))}</div>` : ""}`
      + (t.hasClass("stproot") ? `<div>👑 STP root bridge: the other switches' paths lead here</div>` : "")
      + `<div class="muted">Click for its page and CLI</div>`;
  }
  return "";
}
// Hover notes sit beside what they explain, never on top of it: try right, left, below and above
// the node (with its label) or the pointer on a link, and take the spot that covers the fewest other
// nodes, chips, labels and floating boxes (legend, top flows, Layers) while staying inside the view.
function placeTip(tip, target, pointer) {
  const W = cy.width(), H = cy.height(), w = tip.offsetWidth, h = tip.offsetHeight, gap = 12;
  const bb = target.isNode() ? target.renderedBoundingBox({includeLabels: true})
    : {x1: pointer.x - 6, x2: pointer.x + 6, y1: pointer.y - 6, y2: pointer.y + 6};
  const cx = (bb.x1 + bb.x2) / 2, cyy = (bb.y1 + bb.y2) / 2;
  const spots = [[bb.x2 + gap, cyy - h / 2], [bb.x1 - gap - w, cyy - h / 2], [cx - w / 2, bb.y2 + gap], [cx - w / 2, bb.y1 - gap - h]];
  const box = cy.container().getBoundingClientRect();
  const obstacles = cy.elements(":visible").filter(x => x !== target && (x.isNode() || x.hasClass("link")))
    .map(x => x.renderedBoundingBox({includeLabels: true}))
    .concat([...topoEl.querySelectorAll(".float")].filter(f => f !== tip && f.offsetParent).map(f => {
      const r = f.getBoundingClientRect(); return {x1: r.left - box.left, x2: r.right - box.left, y1: r.top - box.top, y2: r.bottom - box.top}; }));
  const overlap = (x, y) => obstacles.reduce((a, o) =>
    a + Math.max(0, Math.min(x + w, o.x2) - Math.max(x, o.x1)) * Math.max(0, Math.min(y + h, o.y2) - Math.max(y, o.y1)), 0);
  let best = null;
  spots.forEach(([x, y], i) => {
    const fx = Math.max(4, Math.min(x, W - w - 4)), fy = Math.max(4, Math.min(y, H - h - 4));
    // moving it back inside the view may push it onto the target itself: that costs the most
    const onTarget = Math.max(0, Math.min(fx + w, bb.x2) - Math.max(fx, bb.x1)) * Math.max(0, Math.min(fy + h, bb.y2) - Math.max(fy, bb.y1));
    const score = overlap(fx, fy) + onTarget * 50 + i;   // i: prefer right, then left, below, above
    if (!best || score < best.score) best = {x: fx, y: fy, score};
  });
  tip.style.left = `${best.x}px`; tip.style.top = `${best.y}px`;
}
function wireHover() {
  const tip = topoEl && $(".cytip", topoEl); if (!cy || !tip) return;
  cy.on("mouseover", "node, edge", e => { const h = hoverNote(e.target); if (!h) return;
    tip.innerHTML = h; tip.hidden = false; placeTip(tip, e.target, e.renderedPosition || {x: 0, y: 0}); });
  cy.on("mouseout", "node, edge", () => { tip.hidden = true; });
  cy.on("viewport tapstart", () => { tip.hidden = true; });
}

// VLANs overlay: an access link takes its VLAN's colour, a trunk is striped with the VLANs it carries
// and labelled with them and its native VLAN. Colours follow VLAN order, so a lab keeps the same ones.
const VLAN_PALETTE = ["#1c7ed6", "#e8590c", "#2b8a3e", "#c2255c", "#7048e8", "#0c8599", "#e67700", "#5c940d"];
let vlanColor = () => "#888";
function applyVlans() {
  if (!cy) return;
  cy.edges(".link").removeClass("vlan vtrunk");
  const leg = topoEl && $(".vlegend", topoEl);
  if (ovlMode() !== "vlans") { if (leg) leg.hidden = true; VLAN_LEGEND = ""; return; }
  const ports = [];
  for (const [node, sw] of Object.entries(SWITCHES)) for (const b of sw.bridges) if (b.vlan_filtering) for (const p of b.ports) ports.push({node, ...p});
  const vids = [...new Set(ports.flatMap(p => p.vlans.map(v => v.vid)))].sort((a, b) => a - b);
  const used = vids.filter(v => ports.some(p => p.vlans.length === 1 && p.vlans[0].vid === v) || v !== 1);
  vlanColor = v => VLAN_PALETTE[used.indexOf(v) % VLAN_PALETTE.length] || "#888";
  const done = new Set();
  for (const p of ports) {
    const l = lab.links.find(x => (x.a === p.node && x.a_if === p.ifname) || (x.b === p.node && x.b_if === p.ifname));
    if (!l || done.has(l.id)) continue;
    const e = cy.getElementById(l.id); if (!e.length || !p.vlans.length) continue;
    done.add(l.id);
    const tagged = p.vlans.filter(v => !v.untagged).map(v => v.vid), native = (p.vlans.find(v => v.pvid) || {}).vid;
    if (!tagged.length) { e.data("vc", vlanColor(p.vlans[0].vid)); e.addClass("vlan"); continue; }
    const cs = tagged.map(vlanColor), n = Math.max(2, cs.length) * 3, stops = [], pos = [];
    for (let i = 0; i < n; i++) { const c = cs[i % cs.length]; stops.push(c, c); pos.push(`${(100 * i / n).toFixed(1)}%`, `${(100 * (i + 1) / n).toFixed(1)}%`); }
    e.data({vstops: stops.join(" "), vpos: pos.join(" "), vlabel: `${tagged.join(",")}${native ? ` · native ${native}` : ""}`});
    e.addClass("vtrunk");
  }
  if (leg) {
    leg.hidden = !used.length;
    leg.hidden = true;   // shown in the legend box now
    VLAN_LEGEND = used.length ? `${used.map(v => `<span>${sw(vlanColor(v))}${v}</span>`).join("")}<span class="muted">one color = access link; striped = trunk</span>` : "";
    leg.innerHTML = used.length ? `<b>VLANs</b> ${used.map(v => `<span><i style="background:${vlanColor(v)}"></i>${v}</span>`).join("")}<span class="muted">striped = trunk</span>`
      : "";
    if (!used.length && ports.length) { leg.hidden = false; leg.innerHTML = `<span class="muted">No VLANs on these switches yet: every port is in the default VLAN.</span>`; }
  }
}

// Live flooding (ICD §8.9): when a switch sends one frame out of several ports (broadcast, multicast or
// unknown unicast), dots fan out of it along every egress port and the switch shows a flooding badge.
let floodSince = 0, floodBusy = false;
async function floodTick() {
  if (floodBusy || !cy || !lab?.running || !Object.keys(SWITCHES).length || ovlMode() === "off") return;
  floodBusy = true;
  try {
    const r = await api(`/labs/${lab.id}/floods?since=${floodSince || 0}`);
    const fresh = floodSince ? r.floods : [];   // first call only sets the clock: don't replay old floods
    floodSince = r.now;
    const seen = new Set();
    for (const f of fresh.slice(-6)) {
      const key = `${f.node}|${f.src}|${f.dst}`; if (seen.has(key)) continue; seen.add(key);
      const color = f.vlan ? vlanColor(+f.vlan) : f.kind === "broadcast" ? css("--warn") : css("--flow");
      const label = f.kind === "unknown unicast" ? "flood" : f.kind;
      const n = cy.getElementById(f.node);
      if (n.length) { n.addClass("flooding"); clearTimeout(n.scratch("floodT")); n.scratch("floodT", setTimeout(() => n.removeClass("flooding"), 1800)); }
      const fan = () => f.to.forEach(t => sendPacket([f.node, t], label, color, 600));
      if (f.from) { sendPacket([f.from, f.node], f.proto || label, color, 600); setTimeout(fan, 600 * ANIM.k); } else fan();
    }
  } catch {} finally { floodBusy = false; }
}
setInterval(floodTick, 1000);

async function switchTick() {
  clearTimeout(switchTimer);
  if (lab?.running && lab.nodes.some(n => n.kind === "host")) {
    const sw = await api(`/labs/${lab.id}/switches`).catch(() => null);
    if (sw) applySwitchStates(sw);
  } else if (Object.keys(SWITCHES).length) applySwitchStates({});
  switchTimer = setTimeout(switchTick, Math.max(Object.keys(SWITCHES).length ? 2000 : 3000, NF_PREFS.refresh * 1000));
}
const macAges = {};   // node -> mac@port -> first seen (ms), to flash new entries
function switchHtml(id) {
  const s = SWITCHES[id];
  if (!lab.running) return '<div class="empty">Start the lab to see this switch.</div>';
  if (!s) return '<div class="empty">No bridge on this node yet (or still loading).</div>';
  const seen = macAges[id] ||= {}, now = Date.now();
  return s.bridges.map(b => {
    const rootTxt = !b.stp ? "STP is off on this bridge." : b.is_root
      ? "👑 <b>This switch is the root bridge.</b> Every port is designated."
      : `Root bridge <b>${esc(Object.entries(SWITCHES).find(([, v]) => v.bridges.some(x => x.bridge_id === b.root_id))?.[0] || "")}</b> <code>${esc(b.root_id)}</code>, reached through <b>${esc(b.root_port || "?")}</b> at cost ${b.root_cost}.`;
    const ports = b.ports.map(p => {
      const v = p.vlans.map(x => `${x.vid}${x.pvid ? " (native)" : ""}${x.untagged ? "" : " T"}`).join(", ");
      return `<tr><td><b>${esc(p.ifname)}</b></td><td class="muted">${esc(p.peer)}</td>
        <td>${b.stp ? `<span class="sw" style="background:${STP_COLORS()[p.state] || "var(--muted)"}"></span>${esc(p.state)}` : "forwarding"}</td>
        <td>${esc(p.role)}</td><td>${p.cost}</td><td>${esc(v)}</td></tr>`;
    }).join("");
    const fdb = b.fdb.map(f => {
      const k = `${f.mac}@${f.port}`; if (!seen[k]) seen[k] = now;
      const fresh = now - seen[k] < 4000;
      return `<tr class="${fresh ? "macnew" : ""}"><td><code>${esc(f.mac)}</code></td><td>${esc(f.port)}</td><td>${f.vlan ?? ""}</td><td>${f.static ? '<span class="muted">static</span>' : `${f.age ?? ""}s`}</td></tr>`;
    }).join("");
    return `<h3 style="margin:2px 0">${esc(b.name)} <span class="muted" style="font-weight:400">bridge ${esc(b.bridge_id)}${b.vlan_filtering ? " · VLAN-aware" : ""}</span></h3>
      <div>${rootTxt}</div>
      <table class="hops"><tr><th>port</th><th>connects to</th><th>STP state</th><th>role</th><th>cost</th><th>VLANs (T = tagged)</th></tr>${ports}</table>
      <h3 style="margin:10px 0 2px">MAC address table <span class="muted" style="font-weight:400">${b.fdb.filter(f => !f.static).length} learned${b.fdb.some(f => f.static) ? `, ${b.fdb.filter(f => f.static).length} static` : ""}</span></h3>
      ${b.fdb.length ? `<table class="hops"><tr><th>MAC address</th><th>port</th><th>VLAN</th><th>last seen</th></tr>${fdb}</table>`
        : '<div class="muted">Empty: the switch has not seen any frames yet. Ping across it and watch entries appear.</div>'}
      <div class="muted" style="margin-top:6px">Entries flash when learned and disappear after ${b.ageing % 60 ? `${b.ageing} seconds` : b.ageing === 60 ? "1 minute" : `${b.ageing / 60} minutes`} without traffic (the aging time). Static entries never age out.</div>`;
  }).join("<hr>");
}

// ---------------------------------------------------------------- overlay loop
let dashOffset = 0, overlayTimer = null;
function applyLinkStates(ls) {
  const now = performance.now(), mode = ovlMode();
  cy.edges(".link").forEach(e => {
    const s = ls[e.id()]; if (!s) return;
    e.removeClass("up down load fwd rev"); e.addClass(s.up ? "up" : "down");
    const prev = prevCounters && prevCounters.data[e.id()];
    if (!prev || mode !== "load") return;
    const dt = (now - prevCounters.t) / 1000;
    const ab = Math.max(0, (s.a_tx - prev.a_tx) / dt), ba = Math.max(0, (s.b_tx - prev.b_tx) / dt);
    if (ab + ba >= 2) {
      e.addClass("load"); if (ab >= 1) e.addClass("fwd"); if (ba >= 1) e.addClass("rev");
      e.data("rate", `${ab.toFixed(0)} → · ← ${ba.toFixed(0)} pps`);
      e.data("w", 2.5 + Math.min(8, Math.log2(1 + ab + ba) * 1.3));
      e.data("dir", ab >= ba ? -1 : 1);
    }
  });
  prevCounters = {t: now, data: ls};
}
async function overlayTick() {
  clearTimeout(overlayTimer);
  const mode = ovlMode();
  const wantFlows = mode === "flows" || panel("flows") || dv.panels.some(p => p.id.startsWith("node:"));
  if (lab && lab.running) {
    // links and peers in parallel: peers reads every router and can be slow on a busy VM
    const [ls, pd] = await Promise.all([cy ? api(`/labs/${lab.id}/links`).catch(() => null) : null,
      cy && showPeers() ? api(`/labs/${lab.id}/peers`).catch(() => null) : null]);
    if (ls && cy) applyLinkStates(ls);
    applyIfNames();
    if (pd && cy && showPeers()) try { drawPeers(pd); } catch (e) { console.warn("peers", e); }
    if (wantFlows) flowData = await api(`/labs/${lab.id}/flows`).catch(() => flowData);
    drawFlows();
    refreshFlowViews();
  } else { clearLanes(); clearPeers(); }
  overlayTimer = setTimeout(overlayTick, NF_PREFS.refresh * 1000);   // Display ▸ Live refresh
  if (!switchTimer) switchTick();
}
setInterval(() => {
  if (!cy) return; dashOffset = (dashOffset + 1.5) % 1000;
  cy.edges(".link.load").forEach(e => e.style("line-dash-offset", dashOffset * (e.data("dir") || -1)));
  cy.edges(".lane").style("line-dash-offset", -dashOffset);
}, 50);

// ---------------------------------------------------------------- flows (overlay + panel)
const linkById = id => lab.links.find(l => l.id === id);
// A node's simulated Wi-Fi radio (ADR-0018) as a capture point: "radio:<node>:<iface>", one end, no peer
const RADIO = "radio:";
const nodeRadios = id => (lab.nodes.find(v => v.id === id) || {}).radios || [];
const capLink = id => {
  if (!String(id).startsWith(RADIO)) return linkById(id);
  const [node, ifc] = id.slice(RADIO.length).split(":");
  return nodeRadios(node).includes(ifc) ? {id, a: node, a_if: ifc, b: "", b_if: "", radio: true} : undefined;
};
// A node's label without its own name: most labels start with it ("pc3 · Sales"), and the name is already
// shown next to them, so "pc3 / pc3 · Sales" read twice (#342). "pc3" alone adds nothing.
const labelRest = (id, label) => { const s = String(label ?? ""); return s === id ? "" : s.startsWith(id + " · ") ? s.slice(id.length + 3) : s; };
const hopEnds = h => { const l = linkById(h.link); return h.dir === "ab" ? [l.a, l.b, l.a_if, l.b_if] : [l.b, l.a, l.b_if, l.a_if]; };
const visibleFlows = () => flowData.filter(f => showCp() || !f.control);
function flowColor(f) { const i = visibleFlows().findIndex(x => x.id === f.id); return FLOW_COLORS[(i < 0 ? 0 : i) % FLOW_COLORS.length]; }
function orderHops(f) {
  const hops = f.hops.map(h => ({...h, ends: hopEnds(h)}));
  const recv = new Set(hops.map(h => h.ends[1]));
  let cur = hops.find(h => !recv.has(h.ends[0])) || hops[0];
  const out = [];
  while (cur && !out.includes(cur)) { out.push(cur); const at = cur.ends[1]; cur = hops.find(h => h.ends[0] === at && !out.includes(h)); }
  return out.concat(hops.filter(h => !out.includes(h)));
}
function clearLanes() { if (cy) cy.remove(".lane"); }

// ---------------------------------------------------------------- live peering state chips
// Each router's own view of its neighbors (labctl/pyite/peers.py), on its end of the link it uses.
const PEERS = {prev: {}, ends: {}};
const LEVEL_ORDER = ["down", "progress", "steady", "up"];
const PROTO_NAME = {ospf6: "OSPFv3", isis: "IS-IS"};
const protoName = p => PROTO_NAME[p] || p.toUpperCase();
const worst = lvls => lvls.reduce((a, b) => LEVEL_ORDER.indexOf(b) < LEVEL_ORDER.indexOf(a) ? b : a, "up");
function chipText(proto, list) {
  const name = protoName(proto), me = list.find(e => e.self_role)?.self_role;
  const by = {}; list.forEach(e => by[e.state] = (by[e.state] || 0) + 1);
  return `${name} ${me ? me + " · " : ""}` + Object.entries(by).map(([st, n]) => n > 1 ? `${st} ×${n}` : st).join(", ");
}
function clearPeers() { if (cy) cy.remove(".peerchip, .sess"); PEERS.ends = {}; }
function drawPeers(pd) {
  PEERS.last = pd;
  const want = {};
  for (const e of pd.ends || []) {
    if (!e.if || !LAYERS.peer[e.proto]) continue;
    const l = lab.links.find(x => (x.a === e.node && x.a_if === e.if) || (x.b === e.node && x.b_if === e.if));
    if (!l) continue;
    const key = `${l.id}|${l.a === e.node && l.a_if === e.if ? "a" : "b"}`;
    (want[key] ||= {link: l.id, node: e.node, list: []}).list.push(e);
  }
  for (const [key, w] of Object.entries(want)) {
    const protos = {}; w.list.forEach(e => (protos[e.proto] ||= []).push(e));
    const label = Object.entries(protos).map(([p, l]) => chipText(p, l)).join("\n");
    const lvl = worst(w.list.map(e => e.level));
    const tip = w.list.map(e => `${protoName(e.proto)}${e.peer ? " " + e.peer : ""}${e.addr && e.addr !== e.peer ? " (" + e.addr + ")" : ""}: ${e.state}${e.role ? " " + e.role : ""}`).join("\n");
    const id = "chip:" + key;
    let n = cy.getElementById(id);
    if (!n.length) n = cy.add({group: "nodes", data: {id, label, link: w.link, end: w.node}, classes: "peerchip"});
    n.data({label, tip}); LEVEL_ORDER.forEach(c => n.toggleClass(c, c === lvl));
    if (PEERS.prev[id] !== undefined && PEERS.prev[id] !== label) { n.addClass("flash"); setTimeout(() => n.removeClass("flash"), 1500); }
    PEERS.prev[id] = label;
  }
  cy.nodes(".peerchip").forEach(n => { if (!want[n.id().slice(5)]) { n.remove(); delete PEERS.prev[n.id()]; } });
  // sessions between routers that aren't directly linked (iBGP between loopbacks): a dashed line of their own,
  // one per protocol, bowed apart when two routers share several (iBGP and targeted LDP between the same PEs)
  const sess = {}, pairN = {};
  for (const s of pd.sessions || []) {
    if (!LAYERS.peer[s.proto]) continue;
    const [a, b] = [s.a, s.b].sort(), k = `sess:${s.proto}:${a}:${b}`;
    const v = sess[k] ||= {a, b, proto: s.proto, sl: "", tl: "", lv: [], n: (pairN[`${a}:${b}`] = (pairN[`${a}:${b}`] ?? -1) + 1)};
    const txt = `${protoName(s.proto)} ${s.state}`;
    if (s.a === a) v.sl = txt; else v.tl = txt;
    v.lv.push(s.level);
  }
  for (const [id, v] of Object.entries(sess)) {
    let e = cy.getElementById(id);
    if (!e.length) e = cy.add({group: "edges", data: {id, source: v.a, target: v.b}, classes: "sess"});
    e.data({sl: v.sl, tl: v.tl, bow: (v.n % 2 ? -1 : 1) * 40 * (1 + Math.floor(v.n / 2)) * S()}); const lvl = worst(v.lv); ["up", "progress"].forEach(c => e.toggleClass(c, c === lvl));
  }
  cy.edges(".sess").forEach(e => { if (!sess[e.id()]) e.remove(); });
  placeAll();
}
// Each node's label goes below it, unless a link leaves that way: then right, left or above, whichever
// is furthest from its links (below wins a tie, so most labels stay where people expect them).
const LABEL_SIDES = [["bottom", Math.PI / 2], ["right", 0], ["left", Math.PI], ["top", -Math.PI / 2]];
function placeLabels() {
  if (!cy) return;
  cy.nodes().not(LBL_ITEMS).forEach(n => {
    const p = n.position();
    const angles = n.connectedEdges(".link").map(e => { const o = (e.source() === n ? e.target() : e.source()).position();
      return Math.atan2(o.y - p.y, o.x - p.x); });
    const gap = a => angles.length ? Math.min(...angles.map(b => { const d = Math.abs(a - b) % (2 * Math.PI); return Math.min(d, 2 * Math.PI - d); })) : Math.PI;
    let best = LABEL_SIDES[0], bestGap = gap(best[1]) + 0.35;   // a head start for below
    for (const side of LABEL_SIDES.slice(1)) { const g = gap(side[1]); if (g > bestGap) { best = side; bestGap = g; } }
    for (const [s] of LABEL_SIDES) n.toggleClass("lbl-" + s, s === best[0] && s !== "bottom");
  });
}
// ---------------------------------------------------------------- label placement (place.js)
// Every label that can move goes through one pass (PLACE.settle) after anything on the topology changes
// (a node moves, the peering chips or a step card's chips and drops change), against the boxes that never
// move: the node bodies, their captions and the links' own labels. In order, so the earlier keep the better
// spots: port names, a step card's port chips, live peering chips, session labels, drop marks. Each slides
// along its own link (the chips and drop marks may also step a little off it) to the nearest spot that
// covers nothing (user, Dec 8; #100 did this for stage cards). Port names are "soft": a later label may
// sit on one when nothing else is free, never on a node or its caption; a chip first looks further off its
// link than the others do (chipItem, Q73), so on a short link it stacks clear of the port names. A frame's label and tag find their
// spot around the moving dot as it goes (placeMoving). cytoscape keeps each label's last drawn box in
// _private.labelBounds; that is what is measured here (labelBox).
const LBL = {taken: {hard: [], soft: []}, moving: new Map(), queued: false};
const LBL_ITEMS = ".pkt, .pkttag, .peerchip, .simchip, .simdrop";
function labelBox(el, which = "main") {
  el.boundingBox();   // fills _private.labelBounds
  const lb = el._private.labelBounds && el._private.labelBounds[which];
  return lb && lb.w > 0 ? {x1: lb.x1, y1: lb.y1, x2: lb.x2, y2: lb.y2} : null;
}
const bbox = el => { const b = el.boundingBox(); return {x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2}; };
const midOf = b => ({x: (b.x1 + b.x2) / 2, y: (b.y1 + b.y2) / 2});
function schedulePlace() {
  if (LBL.queued) return;
  LBL.queued = true;
  requestAnimationFrame(() => { LBL.queued = false; placeAll(); });
}
// What never moves: node bodies and captions, and link labels (VLAN trunks, hop numbers, link load).
function fixedBoxes() {
  const out = [];
  cy.nodes().not(LBL_ITEMS).forEach(n => {
    if (n.isParent() || !n.visible()) return;
    const b = n.boundingBox({includeLabels: false}); out.push({x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2});
    if (String(n.style("label") || "")) { const c = labelBox(n); if (c) out.push(c); }
  });
  cy.edges(".link").forEach(e => { if (e.visible() && e.pstyle("label").strValue) { const c = labelBox(e); if (c) out.push(c); } });
  return out;
}
// A port name (an edge's source or target label) slides along its link, away from its node, by changing
// its text offset: from where the style puts it to just short of the link's middle; failing that, a few
// pixels up or down as well (a wide caption beside a short link).
function endLabelItem(e, end) {
  const prop = end + "-text-offset", my = end + "-text-margin-y";
  e.removeStyle(prop + " " + my);
  if (!e.pstyle(end + "-label").strValue) return null;
  const b0 = labelBox(e, end); if (!b0) return null;
  const d0 = e.pstyle(prop).pfValue, c0 = midOf(b0), w = b0.x2 - b0.x1, h = b0.y2 - b0.y1;
  const from = end === "source" ? e.sourceEndpoint() : e.targetEndpoint(), m = e.midpoint();
  const len = Math.hypot(m.x - from.x, m.y - from.y) || 1, ux = (m.x - from.x) / len, uy = (m.y - from.y) / len;
  const room = Math.max(d0, len - Math.abs(ux) * w / 2 - Math.abs(uy) * h / 2 - 2), step = 4 * S(), spots = [];
  for (let d = d0; d <= room + 1e-9; d += step)
    for (const dy of [0, 5, -5, 10, -10].map(v => v * S()))
      spots.push({x: c0.x + ux * (d - d0), y: c0.y + uy * (d - d0) + dy, d, dy, cost: d - d0 + 1.5 * Math.abs(dy)});
  spots.sort((p, q) => p.cost - q.cost);
  return {w, h, spots, soft: true, set: s => { if (s.d !== d0) e.style(prop, s.d); if (s.dy) e.style(my, s.dy); }};
}
// A chip (a step card's or a live peering chip) on its link, near the router it belongs to. It never covers
// a port name when a spot that covers nothing is in reach (user, Dec 11, Q73: a chip on eth1 crowds it):
// on a short link the chip slides along towards the middle, then steps off the link, far enough to clear
// a caption beside it or to stack past the other end's chip, before it
// settles for a spot on a port name (choose() takes any clear spot before a soft-only one).
function chipItem(n, me, other, {off0 = 0, normal = null, flip = true, out = null} = {}) {
  if (!me.length || !other.length) return null;
  const p = me.position(), q = other.position(), d = Math.hypot(q.x - p.x, q.y - p.y) || 1;
  const t0 = Math.min(0.42, 62 * S() / d);
  n.position({x: p.x + (q.x - p.x) * t0, y: p.y + (q.y - p.y) * t0});
  const b = bbox(n), w = b.x2 - b.x1, h = b.y2 - b.y1, c = midOf(b), np = n.position();
  // how far it may step off: twice its height (past a caption, or stacked past the other end's chip), or
  // its width beside an upright link, where it has to clear the port names sideways
  const nn = normal || {x: -(q.y - p.y) / d, y: (q.x - p.x) / d}, across = Math.abs(nn.x) * w + Math.abs(nn.y) * h;
  const o = out ?? (h / 2 + 3 * S()), outs = Math.max(2, Math.ceil((Math.max(2 * h, across) + 8 * S()) / o));
  const spots = PLACE.along(p, q, {t0, tMax: 0.5, step: 4 * S(), off0, n: normal, out: o, outs, flip});
  return {w, h, cx: c.x - np.x, cy: c.y - np.y, spots, set: s => n.position({x: s.x, y: s.y})};
}
function placeAll() {
  if (!cy || !lab) return;
  const s = S(), fixed = fixedBoxes(), items = [];
  cy.edges(".link").forEach(e => { if (e.visible()) items.push(endLabelItem(e, "source"), endLabelItem(e, "target")); });
  const drops = [];   // placed last: the chips keep their spots, the marks fit around them
  cy.nodes(".simchip").forEach(n => items.push(chipItem(n, cy.getElementById(n.data("end")), cy.getElementById(n.data("other")))));
  // a live peering chip keeps to its side of the link: the a-end chip on one side, the b-end chip on the
  // other, so the two can't cover each other however short the link is (#117; user, Dec 7: "always two,
  // staggered"). "One side" is above the link where it can be (left of a vertical one).
  // while a step card shows a chip on a port, that port's live chip steps aside (#119): the card is
  // telling the story of that port, and two chips on one port end can't both be read
  const stepEnds = new Set(cy.nodes(".simchip").map(n => n.data("link") + "|" + n.data("end")));
  cy.nodes(".peerchip").forEach(n => n.toggleClass("simhid", stepEnds.has(n.data("link") + "|" + n.data("end"))));
  cy.nodes(".peerchip").not(".simhid").forEach(n => {
    const l = lab.links.find(x => x.id === n.data("link")); if (!l) return;
    const A = cy.getElementById(l.a).position(), B = cy.getElementById(l.b).position();
    let nx = -(B.y - A.y), ny = B.x - A.x; const nl = Math.hypot(nx, ny) || 1; nx /= nl; ny /= nl;
    if (ny > 0 || (ny === 0 && nx > 0)) { nx = -nx; ny = -ny; }
    const side = l.a === n.data("end") ? 1 : -1, off0 = ((n.outerHeight() || 14 * s) / 2 + 3 * s) * side;
    items.push(chipItem(n, cy.getElementById(n.data("end")), cy.getElementById(l.a === n.data("end") ? l.b : l.a),
      {off0, normal: {x: nx, y: ny}, out: 4 * s}));
  });
  cy.edges(".sess").forEach(e => items.push(endLabelItem(e, "source"), endLabelItem(e, "target")));
  // a drop mark (the red dot where a frame stopped, its reason above it) slides back towards the sender,
  // its reason going above or below the dot, and only then a little off the link. Only when none of those
  // is free (a chip holds a short link, #223): between the chip and the receiving node, then further off
  // the link (up to 64 px)
  cy.nodes(".simdrop").forEach(n => {
    const to = cy.getElementById(n.data("to")), from = cy.getElementById(n.data("from"));
    if (!to.length || !from.length) return;
    const p = to.position(), q = from.position();
    n.removeClass("below");
    n.position({x: p.x + (q.x - p.x) * n.data("t"), y: p.y + (q.y - p.y) * n.data("t")});
    const np = n.position(), dot = n.boundingBox({includeLabels: false}), lb = labelBox(n) || {x1: np.x, y1: np.y, x2: np.x, y2: np.y};
    const dotPart = {cx: 0, cy: 0, w: dot.w, h: dot.h}, lw = lb.x2 - lb.x1, lh = lb.y2 - lb.y1, lx = midOf(lb).x - np.x, ly = midOf(lb).y - np.y;
    const spots = [];
    // its reason above the dot, or mirrored under it; on the link first, then a little off it
    const add = (sp, extra) => { for (const below of [false, true]) spots.push({...sp, below, cost: sp.cost + extra + (below ? 2 : 0) + (sp.off ? 60 : 0),
      parts: [dotPart, {cx: lx, cy: below ? -ly : ly, w: lw, h: lh}]}); };
    for (const sp of PLACE.along(p, q, {t0: n.data("t"), tMax: Math.max(n.data("t"), 0.65), step: 4 * s, out: 8 * s, outs: 8}))
      add(sp, Math.abs(sp.off) > 24.5 * s ? 2e4 : 0);
    for (const sp of PLACE.along(p, q, {t0: n.data("t"), tMax: Math.min(n.data("t"), 0.1), step: 4 * s, out: 8 * s, outs: 3}))
      if (sp.t < n.data("t")) add(sp, 1e4);
    spots.sort((u, v) => u.cost - v.cost);
    drops.push({w: dot.w, h: dot.h, spots, set: sp => { n.position({x: sp.x, y: sp.y}); n.toggleClass("below", sp.below); }});
  });
  LBL.taken = PLACE.settle([...items, ...drops], fixed, 1);
  cy.nodes(".pkt").forEach(placeMoving);
}
// A moving frame's label (above its dot) and its tag (pdu.js, under the dot): each keeps its usual place
// while that covers nothing, else moves around the dot (further out, to the other side, or beside it);
// where nothing is clear (a crowded node) it hides, so the names under it stay readable (#135, #548).
// The spot is planned once per hop (PLACE.plan over points along the hop, #308): re-choosing it on every
// animation frame made the label and tag jump from side to side as the dot passed chips and captions. A
// part moves mid-hop at most once, and then glides; it glides to the next hop's spot as well. The hop is
// what sendPacket()/simFrame() put in the dot's scratch ("_hop": {a, b}) before they animate it.
function movingParts(dot) {
  let m = LBL.moving.get(dot.id());
  if (m) return m;
  const parts = [], p = dot.position(), r = dot.outerWidth() / 2 || 6;
  const part = (el, my0) => {
    const b = labelBox(el); if (!b) return;
    const w = b.x2 - b.x1, h = b.y2 - b.y1, c = midOf(b), by = c.y - p.y;
    parts.push({el, my0, w, h, cx: c.x - p.x, cy: by, at: null, from: null, to: null, t0: 0,
      offs: PLACE.around({by, w, h, r: r + 2 * S(), step: 6 * S(), steps: 3})});
  };
  part(dot, dot.pstyle("text-margin-y").pfValue);
  const tag = cy.getElementById("pkttag:" + dot.id());
  if (tag.nonempty()) part(tag, tag.pstyle("text-margin-y").pfValue);
  m = {parts, hop: null, plans: []}; LBL.moving.set(dot.id(), m);
  return m;
}
// Plan each part's spot for the hop a -> b, against the labels that stay put (LBL.taken) and the edges of
// the panel (a spot past them is cut off, #337). The tag keeps off the label too.
function outsideBoxes() {
  const e = cy.extent(), F = 1e6;
  if (!isFinite(e.x1) || !(e.w > 0)) return [];
  return [{x1: -F, y1: -F, x2: e.x1, y2: F}, {x1: e.x2, y1: -F, x2: F, y2: F}, {x1: -F, y1: -F, x2: F, y2: e.y1}, {x1: -F, y1: e.y2, x2: F, y2: F}];
}
function planHop(m, a, b) {
  // port names count as taken here (#548): a frame's label or tag sitting on eth1 reads as the port's name
  const samples = PLACE.samplesOf(a, b, 4 * S()), hard = [...LBL.taken.hard, ...LBL.taken.soft, ...outsideBoxes()];
  m.plans = [];
  m.parts.forEach(pt => {
    const prev = m.plans.map((pl, j) => [pl, m.parts[j]]);
    const smp = !prev.length ? samples : samples.map((s, k) => ({...s, also: prev.map(([pl, q]) => {
      const o = pl.spots[k < pl.at ? 0 : 1];
      return PLACE.box(s.x + o.dx + q.cx, s.y + o.dy + q.cy, q.w, q.h);
    })}));
    m.plans.push(PLACE.plan(smp, pt.offs, pt.w, pt.h, hard, {cx: pt.cx, cy: pt.cy, pad: 1}));
  });
}
function placeMoving(dot) {
  if (!cy || dot.removed() || !dot.hasClass("pkt")) return;
  const m = movingParts(dot), p = dot.position(), now = performance.now();
  const hop = dot.scratch("_hop") || m.still || (m.still = {a: {...p}, b: {...p}});   // no hop given: plan where it is
  if (m.hop !== hop) { m.hop = hop; planHop(m, hop.a, hop.b); }
  const along = PLACE.progress(hop.a, hop.b, p);
  const bb = dot.boundingBox({includeLabels: false}), body = {x1: bb.x1, y1: bb.y1, x2: bb.x2, y2: bb.y2}, under = LBL.taken.soft.some(t => PLACE.hit(body, t));
  if (under !== dot.hasClass("underport")) dot.toggleClass("underport", under);
  m.parts.forEach((pt, i) => {
    if (pt.el.removed() || !m.plans[i]) return;
    const {o: want, clear} = PLACE.planAt(m.plans[i], along);
    if (want !== pt.to) { pt.from = pt.at; pt.to = want; pt.t0 = now; }
    const o = PLACE.glide(pt.from, pt.to, now - pt.t0);
    if (!pt.at || o.dx !== pt.at.dx || o.dy !== pt.at.dy) pt.el.style({"text-margin-x": o.dx, "text-margin-y": pt.my0 + o.dy});
    pt.at = o;
    const fade = clear ? 1 : 0;   // nowhere clear: hidden, not dimmed (#548: a dimmed label read as a stray chip text); the card's table keeps it
    if (pt.fade !== fade) { pt.fade = fade; pt.el.style({"text-opacity": fade, "text-background-opacity": 0.9 * fade, "text-border-opacity": 0.9 * fade}); }
  });
}
// The Top flows box goes in a corner of the topology where it covers no node, caption or chip (#161):
// top left as before, else top right (under the toolbar), bottom right, or bottom left (above the legend).
function placeFlowbox() {
  const box = T(".flowbox");
  if (!cy || !box || box.style.display === "none" || !cy.container()) return;
  const cr = cy.container().getBoundingClientRect(), W = cr.width, H = cr.height, w = box.offsetWidth, h = box.offsetHeight;
  if (!W || !H || !w) return;
  const rel = el => { if (!el || el.hidden || el.style.display === "none" || !el.offsetWidth) return null;
    const r = el.getBoundingClientRect(); return {x1: r.left - cr.left, y1: r.top - cr.top, x2: r.right - cr.left, y2: r.bottom - cr.top}; };
  const taken = [];
  cy.nodes().not(".pkt, .pkttag").forEach(n => { if (n.visible() && !n.isParent()) { const b = n.renderedBoundingBox(); taken.push({x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2}); } });
  const bar = rel(T(".toolbar")), leg = rel(T(".legend")), vleg = rel(T(".vlegend"));
  [bar, leg, vleg].forEach(b => b && taken.push(b));
  const m = 8, spots = [{x: m, y: m}, {x: W - m - w, y: (bar ? bar.y2 : 0) + 6}, {x: W - m - w, y: H - m - h},
    {x: m, y: (leg ? leg.y1 : H) - 6 - h}].map(c => ({x: c.x + w / 2, y: c.y + h / 2, left: c.x, top: c.y}));
  const c = PLACE.choose(spots, w, h, taken, {pad: 2});
  if (c) { box.style.left = c.left + "px"; box.style.top = Math.max(m, c.top) + "px"; }
}
function drawFlows() {
  if (!cy || !lab) return;
  clearLanes();
  const box = T(".flowbox");
  if (ovlMode() !== "flows" || !lab.running) { if (box) box.style.display = "none"; return; }
  const vis = visibleFlows();
  box.style.display = "block";
  box.innerHTML = `<h4>Top flows ${vis.length > TOP_LANES ? `(${TOP_LANES} of ${vis.length})` : ""}</h4>` + (vis.length ? vis.slice(0, TOP_LANES).map(f =>
    `<div class="flowrow ${selectedFlow === f.id ? "sel" : ""}" data-id="${esc(f.id)}"><span class="sw" style="background:${flowColor(f)}"></span><span class="lbl" title="${esc(f.label)}">${esc(f.label)}</span><span class="pps">${f.pps} pps</span></div>`).join("")
    : `<div class="muted">No ${showCp() ? "" : "data-plane "}traffic right now.</div>`);
  $$(".flowrow", box).forEach(r => r.onclick = () => selectFlow(r.dataset.id));
  placeFlowbox();
  const perLink = {};
  vis.slice(0, TOP_LANES).forEach(f => {
    const color = flowColor(f);
    for (const h of f.hops) {
      const [src, dst] = hopEnds(h);
      const idx = perLink[h.link] = (perLink[h.link] ?? -1) + 1;
      cy.add({group: "edges", classes: "lane" + (selectedFlow && selectedFlow !== f.id ? " dim" : ""),
        data: {id: `lane|${f.id}|${h.link}|${h.dir}`, source: src, target: dst, color, off: 10 + idx * 7, w: 1.5 + Math.min(4, Math.log2(1 + h.pps))}});
    }
  });
  if (selectedFlow) markFlowPath();
}
function selectFlow(id) {
  selectedFlow = id;
  const b = T(".clearSel"); if (b) b.style.display = "";
  openPanel("flows", "flows", "Flows", {}, ...WORK);
  drawFlows(); refreshFlowViews();
}
function clearSelection() {
  selectedFlow = null;
  const b = T(".clearSel"); if (b) b.style.display = "none";
  if (cy) cy.elements().removeClass("path");
  drawFlows(); refreshFlowViews();
}
function markFlowPath() {
  const f = flowData.find(x => x.id === selectedFlow);
  cy.elements(".link, node").removeClass("path");
  if (!f) return;
  orderHops(f).forEach((h, i) => {
    const e = cy.getElementById(h.link); e.addClass("path"); e.data("hop", `${i + 1} · ${h.encap}`);
    cy.getElementById(h.ends[0]).addClass("path"); cy.getElementById(h.ends[1]).addClass("path");
  });
}
const flowViews = new Set();   // render functions of open panels that show flows
function refreshFlowViews() { flowViews.forEach(fn => fn()); }

// ---------------------------------------------------------------- flow history (ICD §8.7)
// The VM records every link's control-plane packets for 5 minutes, and data-plane headers on request.
// History mode shows them as a timeline (one tick per packet) over a filterable event list. Clicking
// an event, or replaying, sends that packet across the topology.
const HIST = {mode: "live", data: null, sel: -1, proto: "", link: "", kind: "all", playing: null, timer: null,
  speed: 1, zoom: null, group: true, open: new Set(), dec: null};
const PROTO_COLORS = ["#1c7ed6", "#2b8a3e", "#e8590c", "#ae3ec9", "#0c8599", "#d6336c", "#5c940d", "#f08c00"];
const protoColor = p => { let h = 0; for (const c of p.split(" ")[0]) h = (h * 31 + c.charCodeAt(0)) >>> 0; return PROTO_COLORS[h % PROTO_COLORS.length]; };
const parseDur = d => { const m = String(d ?? "").match(/^(\d+)\s*(s|m)?$/); return m ? +m[1] * (m[2] === "m" ? 60 : 1) : 0; };
const fmtAgo = s => { s = Math.max(0, s); return `-${Math.floor(s / 60)}:${(s % 60).toFixed(1).padStart(4, "0")}`; };
const linkShort = id => { const [a, b] = id.split("--"); return `${a.split(":")[0]}–${b.split(":")[0]}`; };
async function recordData(seconds) {
  if (!lab?.running) return alert("Start the lab first.");
  const r = await post(`/labs/${lab.id}/record`, {seconds});
  HIST.recUntil = r.until * 1000; flowViews.forEach(v => v(true));
}
const histEvents = () => (HIST.data?.events || []).filter(e =>
  (!HIST.proto || e.proto === HIST.proto) && (!HIST.link || e.link === HIST.link) &&
  (HIST.kind === "all" || (HIST.kind === "control") === e.control) &&
  (!HIST.zoom || (e.t >= HIST.zoom[0] && e.t <= HIST.zoom[1])));
// One exchange: consecutive packets of the same protocol, each within 1 s of the last (an OSPF
// adjacency coming up, a DHCP handshake, an ARP request and its reply). Returns [[first, last], …].
function histExchanges(evs) {
  const out = [];
  evs.forEach((e, i) => {
    const g = out[out.length - 1];
    if (g && evs[g[1]].proto === e.proto && e.t - evs[g[1]].t <= 1) g[1] = i; else out.push([i, i]);
  });
  return out;
}
const exKey = e => `${e.t}|${e.proto}`;
// the same frame seen on several links within a few ms: one flooded or forwarded frame
function histGroup(all, i) {
  const e = all[i], out = [i];
  for (let j = i + 1; j < all.length && all[j].t - e.t < 0.005; j++) if (all[j].info === e.info && all[j].proto === e.proto) out.push(j);
  return out;
}
function histSend(e) {
  if (lab.links.some(l => l.id === e.link || `${l.a}:${l.a_if}--${l.b}:${l.b_if}` === e.link))
    sendPacket([e.from, e.to], e.proto, protoColor(e.proto), 600);
}
function histStop() { clearTimeout(HIST.playing); HIST.playing = null; }

components.flows = (params, el) => {
  const header = () => {
    const rec = (HIST.recUntil || 0) > Date.now() ? Math.ceil((HIST.recUntil - Date.now()) / 1000) : 0;
    return `<div class="row flowbar">
      <span class="seg"><button data-mode="live" class="${HIST.mode === "live" ? "on" : ""}">● Live</button><button data-mode="history" class="${HIST.mode === "history" ? "on" : ""}">◷ History</button></span>
      <span class="spacer"></span>
      <button class="recdata" title="Record every packet's headers on every link, so data traffic shows in History too">${rec ? `⏺ Recording data… ${Math.floor(rec / 60)}:${String(rec % 60).padStart(2, "0")}` : "⏺ Record data 2 min"}</button>
      <a class="btn" href="/api/labs/${lab.id}/history.pcap" download title="Everything recorded, as a pcap for Wireshark">⤓ pcap</a></div>`;
  };
  const wireHeader = () => {
    $$(".flowbar [data-mode]", el).forEach(b => b.onclick = () => {
      HIST.mode = b.dataset.mode; histStop(); clearInterval(HIST.timer); HIST.timer = null;
      if (HIST.mode === "history") { HIST.data = null; loadHist(); HIST.timer = setInterval(() => { if (!HIST.playing) loadHist(); }, 5000); }
      draw(true);
    });
    $(".flowbar .recdata", el).onclick = () => recordData(120).catch(e => alert(e.message));
  };
  const loadHist = async () => {
    if (!lab) return;
    try { HIST.data = await api(`/labs/${lab.id}/history`); HIST.recUntil = (HIST.data.recording_until || 0) * 1000; }
    catch (e) { HIST.data = {events: [], error: e.message}; }
    if (HIST.mode === "history") drawHist();
  };
  const drawHist = () => {
    const d = HIST.data;
    if (!d) { el.innerHTML = `<div class="panel">${header()}<div class="empty">Loading history…</div></div>`; return wireHeader(); }
    if (HIST.zoom && (HIST.zoom[1] < d.start || HIST.zoom[0] > d.now)) HIST.zoom = null;   // zoomed range rotated out
    const [t0, t1] = HIST.zoom || [d.start, d.now], span = Math.max(t1 - t0, 1e-3);
    const evs = histEvents(), X = t => ((t - t0) / span * 1000).toFixed(1);
    const protos = [...new Set(d.events.map(e => e.proto))].sort(), links = [...new Set(d.events.map(e => e.link))].sort();
    const sel = evs[HIST.sel];
    const ticks = evs.map((e, i) => `<line x1="${X(e.t)}" x2="${X(e.t)}" y1="${e.control ? 2 : 12}" y2="${e.control ? 20 : 30}" stroke="${protoColor(e.proto)}" stroke-width="${i === HIST.sel ? 4 : 1.5}" data-i="${i}"/>`).join("");
    const cursor = sel ? `<line x1="${X(sel.t)}" x2="${X(sel.t)}" y1="0" y2="32" stroke="var(--ink)" stroke-width="2"/>` : "";
    const row = (e, i, cls = "") => `<tr class="ev${cls}${i === HIST.sel ? " sel" : ""}" data-i="${i}"><td class="muted">${fmtAgo(d.now - e.t)}</td><td>${esc(linkShort(e.link))}</td><td><span class="sw" style="background:${protoColor(e.proto)}"></span>${esc(e.proto)}${e.control ? "" : ' <span class="pill">data</span>'}</td><td>${esc(e.src)} → ${esc(e.dst || "")}</td><td class="muted info">${esc(e.info)}</td></tr>`;
    let rows;
    if (!HIST.group) rows = evs.map((e, i) => row(e, i)).join("");
    else rows = histExchanges(evs).map(([a, b]) => {
      if (a === b) return row(evs[a], a);
      const k = exKey(evs[a]), open = HIST.open.has(k) || (HIST.sel >= a && HIST.sel <= b);
      const ls = [...new Set(evs.slice(a, b + 1).map(e => linkShort(e.link)))];
      const dur = evs[b].t - evs[a].t;
      return `<tr class="grp${open ? " open" : ""}" data-k="${esc(k)}" data-a="${a}"><td class="muted">${fmtAgo(d.now - evs[a].t)}</td><td>${esc(ls.length > 2 ? `${ls.length} links` : ls.join(", "))}</td>
        <td><span class="caret">${open ? "▾" : "▸"}</span> <span class="sw" style="background:${protoColor(evs[a].proto)}"></span>${esc(evs[a].proto)} <b>×${b - a + 1}</b></td>
        <td class="muted">${dur < 1 ? `${Math.round(dur * 1000)} ms` : `${dur.toFixed(1)} s`}</td><td class="muted info">${esc(evs[a].info)}</td></tr>`
        + (open ? evs.slice(a, b + 1).map((e, j) => row(e, a + j, " member")).join("") : "");
    }).join("");
    const dec = sel && HIST.dec && HIST.dec.pk === sel.pk ? HIST.dec : null;
    const decode = !sel ? "" : `<div class="decode"><div class="row"><b>Packet decode</b><span class="muted">${esc(sel.proto)} on ${esc(linkShort(sel.link))}, ${fmtAgo(d.now - sel.t)}</span><span class="spacer"></span><button class="icon dx" aria-label="Close the decode" data-tip>✕</button></div>
      <pre>${HIST.playing ? "Pause the replay to decode a packet." : !sel.pk ? "This packet can't be decoded." : !dec ? "Decoding…" : esc(dec.err || dec.text)}</pre></div>`;
    el.innerHTML = `<div class="panel hist${sel ? " has-dec" : ""}">${header()}
      <div class="tlwrap"><svg class="timeline" viewBox="0 0 1000 32" preserveAspectRatio="none"><rect x="0" y="0" width="1000" height="32" fill="var(--code)"/>${ticks}${cursor}<rect class="zr" x="0" y="0" width="0" height="32"/></svg></div>
      <div class="row muted tl-axis"><span>${fmtAgo(d.now - t0)}</span><span class="spacer"></span>${HIST.zoom ? `<span>zoomed to ${(t1 - t0).toFixed(1)} s · <a href="#" class="unzoom">show all</a></span><span class="spacer"></span>` : `<span class="tl-hint">drag across the timeline to zoom</span><span class="spacer"></span>`}<span>${t1 >= d.now - 0.5 ? "now" : fmtAgo(d.now - t1)}</span></div>
      <div class="row">
        <button class="play">${HIST.playing ? "⏸ Pause" : "▶ Replay"}</button>
        <select class="f-speed" title="Replay speed">${[0.5, 1, 2, 4].map(v => `<option value="${v}" ${v === HIST.speed ? "selected" : ""}>${v}×</option>`).join("")}</select>
        <select class="f-proto"><option value="">all protocols</option>${protos.map(p => `<option ${p === HIST.proto ? "selected" : ""}>${esc(p)}</option>`).join("")}</select>
        <select class="f-link"><option value="">all links</option>${links.map(l => `<option value="${esc(l)}" ${l === HIST.link ? "selected" : ""}>${esc(linkShort(l))}</option>`).join("")}</select>
        <select class="f-kind">${["all", "control", "data"].map(k => `<option ${k === HIST.kind ? "selected" : ""}>${k}</option>`).join("")}</select>
        <label class="muted" title="Fold each exchange (packets of one protocol less than a second apart) into one row"><input type="checkbox" class="f-group" ${HIST.group ? "checked" : ""}> group exchanges</label>
        <span class="muted">${evs.length} packets${d.truncated ? " (newest only)" : ""}</span></div>
      ${evs.length ? `<div class="evlist"><table class="hops"><tr><th>when</th><th>link</th><th>protocol</th><th>from → to</th><th>what</th></tr>${rows}</table></div>`
        : `<div class="empty">${d.error ? esc(d.error) : HIST.zoom ? "No packets in the zoomed range." : lab.running ? "Nothing recorded in the last 5 minutes yet. Protocol traffic (hellos, ARP, DHCP…) appears here as it happens; press Record data to include pings and other traffic." : "Start the lab: protocol traffic is recorded from the moment it starts."}</div>`}
      ${decode}
    </div>`;
    wireHeader();
    const loadDecode = e => {
      if (!e?.pk || HIST.playing || (HIST.dec && HIST.dec.pk === e.pk)) return;
      HIST.dec = {pk: e.pk};
      api(`/labs/${lab.id}/decode?pk=${encodeURIComponent(e.pk)}&t=${e.t}`)
        .then(r => { HIST.dec = {pk: e.pk, text: r.text}; }, err => { HIST.dec = {pk: e.pk, err: err.message}; })
        .then(() => { if (HIST.mode === "history" && histEvents()[HIST.sel]?.pk === e.pk) drawHist(); });
    };
    const select = (i, send = true) => {
      HIST.sel = i; const e = histEvents()[i]; if (!e) return;
      loadDecode(e); drawHist(); if (send) histSend(e);
      $(`tr.ev[data-i="${i}"]`, el)?.scrollIntoView({block: "nearest"});
    };
    if (sel) loadDecode(sel);
    $$("tr.ev", el).forEach(r => r.onclick = () => { histStop(); select(+r.dataset.i); });
    $$("tr.grp", el).forEach(r => r.onclick = () => {
      const k = r.dataset.k, a = +r.dataset.a;
      if (r.classList.contains("open")) { HIST.open.delete(k); if (HIST.sel >= a) HIST.sel = -1; }
      else HIST.open.add(k);
      drawHist();
    });
    const dx = $(".decode .dx", el); if (dx) dx.onclick = () => { HIST.sel = -1; drawHist(); };
    const unz = $(".unzoom", el); if (unz) unz.onclick = ev => { ev.preventDefault(); HIST.zoom = null; HIST.sel = -1; drawHist(); };
    // the timeline: a click picks the nearest packet, a drag zooms to the dragged range
    const svg = $("svg.timeline", el), zr = $(".zr", svg);
    svg.onmousedown = ev => {
      if (ev.button !== 0) return;
      const box = svg.getBoundingClientRect(), x0 = ev.clientX;
      const vx = cx => Math.min(1000, Math.max(0, (cx - box.left) / box.width * 1000));
      const move = m => { const a = vx(x0), b = vx(m.clientX); zr.setAttribute("x", Math.min(a, b)); zr.setAttribute("width", Math.abs(b - a)); };
      const up = u => {
        document.removeEventListener("mousemove", move); document.removeEventListener("mouseup", up);
        const tAt = cx => t0 + vx(cx) / 1000 * span;
        if (Math.abs(u.clientX - x0) > 6) {
          const a = tAt(Math.min(x0, u.clientX)), b = tAt(Math.max(x0, u.clientX));
          HIST.zoom = [a, b]; HIST.sel = -1; histStop(); return drawHist();
        }
        const all = histEvents(); if (!all.length) return;
        const t = tAt(u.clientX);
        let best = 0; all.forEach((e, i) => { if (Math.abs(e.t - t) < Math.abs(all[best].t - t)) best = i; });
        histStop(); select(best);
      };
      document.addEventListener("mousemove", move); document.addEventListener("mouseup", up);
      ev.preventDefault();
    };
    $(".f-proto", el).onchange = e => { HIST.proto = e.target.value; HIST.sel = -1; drawHist(); };
    $(".f-link", el).onchange = e => { HIST.link = e.target.value; HIST.sel = -1; drawHist(); };
    $(".f-kind", el).onchange = e => { HIST.kind = e.target.value; HIST.sel = -1; drawHist(); };
    $(".f-speed", el).onchange = e => { HIST.speed = +e.target.value; };
    $(".f-group", el).onchange = e => { HIST.group = e.target.checked; drawHist(); };
    $(".play", el).onclick = () => {
      if (HIST.playing) { histStop(); return drawHist(); }
      const all = histEvents(); if (!all.length) return;
      // replay from the selected packet; real gaps are compressed to 0.15–0.8 s so long silences don't
      // drag, then divided by the speed
      const step = i => {
        if (i >= all.length) { histStop(); return drawHist(); }
        const grp = histGroup(all, i), next = grp[grp.length - 1] + 1;
        select(i); grp.slice(1).forEach(j => histSend(all[j]));   // a flood fans out together
        const gap = next < all.length ? all[next].t - all[i].t : 0;
        HIST.playing = setTimeout(() => step(next), Math.min(800, Math.max(150, gap * 1000)) / HIST.speed);
      };
      HIST.playing = -1; step(HIST.sel >= 0 && HIST.sel < all.length - 1 ? HIST.sel : 0);
    };
  };
  const draw = force => {
    if (!lab) return;
    if (HIST.mode === "history") { if (force === true || !$(".hist", el)) drawHist(); return; }
    if (selectedFlow) {
      const f = flowData.find(x => x.id === selectedFlow);
      if (!f) { el.innerHTML = `<div class="panel"><button class="back">← all flows</button><div class="empty">This flow has stopped.</div></div>`; }
      else {
        const hops = orderHops(f);
        el.innerHTML = `<div class="panel"><div class="row"><button class="back">← all flows</button></div>
          <h3 style="margin:4px 0">${esc(f.label)}</h3><div class="muted">${esc(f.src)} → ${esc(f.dst || "—")} · ${esc(f.proto)} · ${f.pps} pps</div>
          <table class="hops"><tr><th>#</th><th>from</th><th>to</th><th>encapsulation on the wire</th><th>pps</th></tr>
          ${hops.map((h, i) => `<tr><td>${i + 1}</td><td>${esc(h.ends[0])} <span class="muted">${esc(h.ends[2])}</span></td><td>${esc(h.ends[1])} <span class="muted">${esc(h.ends[3])}</span></td><td><code>${esc(h.encap)}</code></td><td>${h.pps}</td></tr>`).join("")}</table>
          <div class="muted">Watch the encapsulation column change as the packet crosses an MPLS or SRv6 domain.</div></div>`;
      }
      $(".back", el).onclick = clearSelection;
      return;
    }
    const vis = visibleFlows();
    el.innerHTML = `<div class="panel">${header()}<div class="muted">Live flows over the last 3 s${lab.running ? "" : " (lab stopped)"}. Click one for its hop-by-hop path and encapsulation.</div>` +
      (vis.length ? `<table class="hops"><tr><th></th><th>flow</th><th>pps</th><th>links</th></tr>` + vis.map(f =>
        `<tr class="flowrow" data-id="${esc(f.id)}"><td><span class="sw" style="background:${flowColor(f)}"></span></td><td>${esc(f.label)}${f.control ? ' <span class="pill">control</span>' : ""}</td><td>${f.pps}</td><td>${f.hops.length}</td></tr>`).join("") + "</table>"
       : '<div class="empty">No flows right now. Run something from the Tests panel.</div>') + "</div>";
    $$(".flowrow", el).forEach(r => r.onclick = () => selectFlow(r.dataset.id));
    wireHeader();
  };
  flowViews.add(draw); draw();
  if (HIST.mode === "history" && !HIST.timer) { loadHist(); HIST.timer = setInterval(() => { if (!HIST.playing) loadHist(); }, 5000); }
  return {dispose: () => { flowViews.delete(draw); histStop(); clearInterval(HIST.timer); HIST.timer = null; }};
};

// =====================================================================================
// Node window: CLI / Shell terminal tabs beside the views and a command box
// =====================================================================================
const nodeViews = {};   // node id -> setView of its open node window
function openNode(id, view = null) {
  const p = openPanel(`node:${id}`, "node", id, {node: id, view}, ...WORK);
  if (view && nodeViews[id]) nodeViews[id](view);
  return p;
}
function openTerm(id, mode = "cli") { return openNode(id, mode === "shell" ? "__shell" : "__cli"); }

function nodeFlowsHtml(id) {
  const rows = [];
  for (const f of visibleFlows()) {
    const ins = f.hops.filter(h => hopEnds(h)[1] === id), outs = f.hops.filter(h => hopEnds(h)[0] === id);
    if (!ins.length && !outs.length) continue;
    rows.push(`<tr class="flowrow" data-id="${esc(f.id)}"><td><span class="sw" style="background:${flowColor(f)}"></span></td><td>${esc(f.label)}</td>
      <td>${ins.map(h => esc(hopEnds(h)[3]) + ` <span class="muted">${esc(h.encap)}</span>`).join("<br>") || '<span class="muted">originated</span>'}</td>
      <td>${outs.map(h => esc(hopEnds(h)[2]) + ` <span class="muted">${esc(h.encap)}</span>`).join("<br>") || '<span class="muted">terminated</span>'}</td><td>${f.pps}</td></tr>`);
  }
  return rows.length ? `<table class="hops"><tr><th></th><th>flow</th><th>in</th><th>out</th><th>pps</th></tr>${rows.join("")}</table>`
    : `<div class="muted">No ${showCp() ? "" : "data-plane "}flows through this node right now.</div>`;
}

// The command box's grey example: one that works in this lab, picked by its protocol (Gitea #85).
const CMD_HINTS = [   // [lab id or track matches, SR Linux, FRR]
  [/isis/, "show network-instance default protocols isis adjacency", "show isis neighbor"],
  [/ospf/, "show network-instance default protocols ospf neighbor", "show ip ospf neighbor"],
  [/mpls|ldp/, "show interface brief", "show mpls ldp neighbor"],
  [/bgp|edge|evpn|vxlan|datacenter/, "show network-instance default protocols bgp neighbor", "show bgp summary"],
];
function cmdHint(kind) {
  if (kind !== "srl" && kind !== "frr") return "ip -br addr";
  const hit = CMD_HINTS.find(([re]) => re.test(`${lab.id} ${lab.track || ""}`));
  return hit ? hit[kind === "srl" ? 1 : 2] : "show interface brief";
}
components.node = (params, el, panelApi) => {
  const id = params.node, n = lab.nodes.find(x => x.id === id);
  if (!n) { el.innerHTML = `<div class="empty">No node ${esc(id)} in this lab.</div>`; return; }
  const host = n.kind === "host";
  el.innerHTML = `<div class="panel nodepanel">
    <div class="nodehead"><h3>${esc(id)}</h3><span class="pill">${esc(n.kind)}</span><span class="muted">${esc(labelRest(id, n.label))}</span></div>
    ${webPages(id).length ? `<div class="webpages"><span class="muted">Web pages</span>${webPages(id).map(w => webButton(w)).join("")}</div>` : ""}
    <div class="subtabs views">
      <button data-v="__cli" title="${host ? "bash on this host" : `The node CLI (${n.kind === "srl" ? "sr_cli" : "vtysh"})`}">&gt;_ ${host ? "Terminal" : "CLI"}</button>${host ? "" : '<button data-v="__shell" title="Linux shell in the node container">$ Shell</button>'}
      <span class="sep"></span>${host ? '<button data-v="__switch" class="swbtn" style="display:none">Switch</button>' : ""}<button data-v="__flows">Flows</button>${n.views.map(v => `<button data-v="${esc(v)}">${esc(v)}</button>`).join("")}</div>
    <div class="viewpane"><div class="out"></div>
      <div class="row"><input class="cmd" style="flex:1" placeholder="${esc(cmdHint(n.kind))}">
        <label class="muted"><input type="checkbox" class="sh"> shell</label><button class="run">Run</button></div></div>
    <div class="termpane" data-mode="cli"></div><div class="termpane" data-mode="shell"></div></div>`;
  let current = null, drawFlowsHere = null;
  const out = $(".out", el), viewpane = $(".viewpane", el);
  const shells = {};   // mode -> mounted terminal, kept connected while other tabs are shown
  const setView = async name => {
    current = name;
    $$(".views button", el).forEach(b => b.classList.toggle("on", b.dataset.v === name));
    if (drawFlowsHere) { flowViews.delete(drawFlowsHere); switchViews.delete(drawFlowsHere); drawFlowsHere = null; }
    const mode = name === "__cli" ? "cli" : name === "__shell" ? "shell" : null;
    viewpane.style.display = mode ? "none" : "";
    $$(".termpane", el).forEach(t => t.style.display = t.dataset.mode === mode ? "" : "none");
    if (mode) {
      if (!shells[mode]) shells[mode] = mountTerm($(`.termpane[data-mode="${mode}"]`, el), id, mode);
      shells[mode].resize(); shells[mode].focus();
      return;
    }
    if (name === "__switch") {
      drawFlowsHere = () => { out.innerHTML = `<div class="panel switchview">${switchHtml(id)}</div>`; };
      switchViews.add(drawFlowsHere); drawFlowsHere(); return;
    }
    if (name === "__flows") {
      drawFlowsHere = () => { out.innerHTML = nodeFlowsHtml(id); $$(".flowrow", out).forEach(r => r.onclick = () => selectFlow(r.dataset.id)); };
      flowViews.add(drawFlowsHere); drawFlowsHere(); return;
    }
    if (!lab.running) { out.innerHTML = '<pre class="muted">Start the lab to inspect this node.</pre>'; return; }
    out.innerHTML = "<pre>…</pre>";
    try { const r = await api(`/labs/${lab.id}/view?node=${id}&name=${encodeURIComponent(name)}`); if (current === name) out.innerHTML = `<pre># ${esc(r.cmd)}\n\n${esc(r.out)}</pre>`; }
    catch (e) { out.innerHTML = `<pre>${esc(e.message)}</pre>`; }
  };
  const run = async () => {
    const box = $(".cmd", el);
    if (!box.value.trim()) box.value = box.placeholder;   // Run on an empty box runs the example, shown in the box (#85)
    const cmd = box.value.trim(); if (!cmd) return;
    current = null; $$(".views button", el).forEach(b => b.classList.remove("on"));
    out.innerHTML = "<pre>…</pre>";
    try { const r = await post(`/labs/${lab.id}/exec`, {node: id, cmd, shell: $(".sh", el).checked}); out.innerHTML = `<pre># ${esc(cmd)}\n\n${esc(r.out)}</pre>`; }
    catch (e) { out.innerHTML = `<pre>${esc(e.message)}</pre>`; }
  };
  $(".views", el).onclick = e => { const b = e.target.closest("button"); b && b.dataset.v && setView(b.dataset.v); };
  $(".run", el).onclick = run;
  $(".cmd", el).onkeydown = e => e.key === "Enter" && run();
  nodeViews[id] = setView;
  const showSwBtn = () => { const b = $(".swbtn", el); if (b) b.style.display = SWITCHES[id] ? "" : "none"; };
  switchViews.add(showSwBtn); showSwBtn();
  const webState = wireWeb(el); webHooks.add(webState);
  setView(params.view || (SWITCHES[id] ? "__switch" : lab.running ? "__cli" : n.views[0] || "__flows"));
  return {
    resize: () => Object.values(shells).forEach(t => t.resize()),
    dispose: () => {
      if (drawFlowsHere) { flowViews.delete(drawFlowsHere); switchViews.delete(drawFlowsHere); }
      switchViews.delete(showSwBtn); webHooks.delete(webState);
      Object.values(shells).forEach(t => t.dispose());
      if (nodeViews[id] === setView) delete nodeViews[id];
    },
  };
};

// =====================================================================================
// Terminal (xterm.js over a WebSocket into `docker exec -it`), shown in node windows.
// The stand-alone term panel remains so layouts saved before terminals moved into node windows still open.
// =====================================================================================
const terms = {};   // "node:mode" -> {term, send, ready}
const prefsHooks = new Set();   // restyle callbacks run when the Display preferences change
components.term = (params, el) => {
  el.innerHTML = `<div class="panel flush"></div>`;
  return mountTerm($(".panel", el), params.node, params.mode || "cli");
};
function mountTerm(holder, node, mode) {
  const key = `${node}:${mode}`;
  holder.innerHTML = `<div class="term"><span class="status pill">connecting…</span></div>`;
  const box = $(".term", holder), status = $(".status", holder);
  const term = new Terminal({
    fontFamily: 'ui-monospace, "SF Mono", Menlo, monospace', fontSize: Math.round(13 * S()), cursorBlink: true, scrollback: 5000, allowProposedApi: true,   // decorations: Play's highlight:
    theme: {background: css("--term-bg"), foreground: css("--term-fg"), cursor: css("--accent"), selectionBackground: "#4c8dff55"},
  });
  const fit = new FitAddon.FitAddon();
  term.loadAddon(fit);
  term.open(box);
  // `ready` is for pastes: it resolves once the node's shell or CLI has drawn its prompt (its first
  // output, then 0.4 s of quiet; 6 s after connecting at the latest), not when the WebSocket opens.
  // Text pasted before vtysh's readline is up is echoed raw and its lines run without Enter (#727).
  let ws = null, closedByUs = false, readyResolve, quietTimer = 0, fallbackTimer = 0;
  const state = {term, ready: new Promise(r => readyResolve = r)};
  const promptUp = () => { clearTimeout(quietTimer); clearTimeout(fallbackTimer); readyResolve(); };
  const send = data => ws && ws.readyState === 1 && ws.send(new TextEncoder().encode(data));
  term.onData(send);
  // Resize only when the panel is visible and the grid really changed: every resize makes the
  // node's CLI (SR Linux especially) redraw its prompt, and a burst of them while a panel is
  // dragged or a tab is switched garbles the screen and jumps the scrollback.
  let sentSize = "", resizeTimer = 0;
  const resizeNow = () => {
    if (!box.offsetWidth || !box.offsetHeight) return;
    try { fit.fit(); } catch {}
    const size = `${term.cols}x${term.rows}`;
    if (size !== sentSize && ws && ws.readyState === 1) { sentSize = size; ws.send(JSON.stringify({resize: [term.cols, term.rows]})); }
  };
  const resize = () => { clearTimeout(resizeTimer); resizeTimer = setTimeout(resizeNow, 120); };
  const connect = () => {
    if (!lab.running) { status.textContent = "lab stopped"; return; }
    try { fit.fit(); } catch {}
    const proto = location.protocol === "https:" ? "wss" : "ws";
    sentSize = `${term.cols}x${term.rows}`;
    ws = new WebSocket(`${proto}://${location.host}/api/labs/${lab.id}/term?node=${encodeURIComponent(node)}&mode=${mode}&cols=${term.cols}&rows=${term.rows}`);
    ws.binaryType = "arraybuffer";
    ws.onopen = () => { status.textContent = "connected"; status.className = "status pill run"; fallbackTimer = setTimeout(promptUp, 6000); setTimeout(() => status.style.display = "none", 1500); term.focus(); };
    ws.onmessage = e => { term.write(new Uint8Array(e.data)); clearTimeout(quietTimer); quietTimer = setTimeout(promptUp, 400); };
    ws.onclose = () => {
      status.style.display = ""; status.className = "status pill";
      status.textContent = closedByUs ? "closed" : "disconnected — click to reconnect";
      if (!closedByUs) term.write("\r\n\x1b[2m[session ended — click the badge to reconnect]\x1b[0m\r\n");
    };
  };
  status.onclick = () => { if (!ws || ws.readyState > 1) { term.reset(); state.ready = new Promise(r => readyResolve = r); connect(); } };
  state.reconnect = () => { if (lab.running && (!ws || ws.readyState > 1)) status.onclick(); };
  state.paste = async text => { await state.ready; term.paste(text); term.focus(); };
  terms[key] = state;
  const restyle = () => {
    term.options.fontSize = Math.round(13 * S());
    term.options.theme = {background: css("--term-bg"), foreground: css("--term-fg"), cursor: css("--accent"), selectionBackground: "#4c8dff55"};
    resize();
  };
  prefsHooks.add(restyle);
  const ro = new ResizeObserver(() => resize());
  ro.observe(box);
  requestAnimationFrame(connect);
  return {resize, focus: () => term.focus(),
    dispose: () => { closedByUs = true; clearTimeout(resizeTimer); clearTimeout(quietTimer); clearTimeout(fallbackTimer); ro.disconnect(); prefsHooks.delete(restyle); if (ws) ws.close(); term.dispose(); if (terms[key] === state) delete terms[key]; }};
}

// =====================================================================================
// Capture panel (decoded with tshark)
// =====================================================================================
// The presets live in protocols.yaml (CAPTURE_PRESETS, protocols.js): the lab's own protocols as chips, the rest
// under "More ▾", grouped and searchable (user, Dec 13: grouped dropdown).
const presetChip = p => `<button data-f="${esc(p.filter)}" data-name="${esc(p.name)}" title="${esc(`${p.explain || ""}\n${p.filter ? `filter: ${p.filter}` : "no filter"}`)}">${esc(p.name)}</button>`;
const PKT_RE = /^\s*(\d+)\s+([\d.]+)\s+(\S+)\s+(?:→|->)\s+(\S+)\s+(\S+)\s+(\d+)\s*(.*)$/;

function openCapture(linkId, side, extra = {}) {   // extra: {filter, go} starts it with that filter (Play's capture:)
  const l = capLink(linkId);
  return openPanel(`cap:${linkId}`, "capture", l.radio ? `⦿ ${l.a}:${l.a_if} (radio)` : `⦿ ${l.a}–${l.b}`, {link: linkId, side, ...extra}, "cap:*", ...WORK);
}
function pktCard(text) {
  const lines = text.split("\n"), m = lines[0].match(PKT_RE);
  const d = document.createElement("details"); d.className = "pkt";
  if (!m) { d.innerHTML = `<summary><span class="info muted">${esc(lines[0])}</span></summary>`; return d; }
  const [, n, , src, dst, proto, , info] = m;
  const msgs = [...new Set(info.match(/\b(OPEN|UPDATE|KEEPALIVE|NOTIFICATION|ROUTE-REFRESH)\b/g) || [])];
  const infoHtml = msgs.length ? msgs.map(x => `<span class="msg ${x}">${x}</span>`).join(", ") + " " + esc(info.replace(/(OPEN|UPDATE|KEEPALIVE|NOTIFICATION|ROUTE-REFRESH) Message,? ?/g, "")) : esc(info);
  d.innerHTML = `<summary><span class="n">${n}</span><span class="badge ${esc(proto.toLowerCase())}">${esc(proto)}</span><span class="addr">${esc(src)} → ${esc(dst)}</span><span class="info">${infoHtml}</span></summary>` +
    (lines.length > 1 ? `<pre>${esc(lines.slice(1).join("\n"))}</pre>` : "");
  return d;
}
components.capture = (params, el) => {
  const l = capLink(params.link);
  if (!l) { el.innerHTML = '<div class="empty">This link is not in the current lab.</div>'; return; }
  const ep = (n, i) => `<option value="${esc(n)}|${esc(i)}" ${params.side === n ? "selected" : ""}>${esc(n)} ${esc(i)}</option>`;
  // Edgeshark's packetflix link for the chosen end: opens Wireshark live, if Wireshark and Edgeshark's plugin are installed
  const pflix = (node, ifc) => "packetflix:ws://localhost:5001/capture?container=" + encodeURIComponent(JSON.stringify({"network-interfaces": [ifc], name: `${lab.container_prefix || `nf-${lab.id}-`}${node}`, type: "docker", prefix: ""})) + "&nif=" + encodeURIComponent(ifc);
  el.innerHTML = `<div class="panel" style="display:flex;flex-direction:column">
    <div class="row" style="margin-top:0"><b>${l.radio ? `${esc(l.a)}:${esc(l.a_if)} (simulated Wi-Fi radio)` : `${esc(l.a)}:${esc(l.a_if)} ⟷ ${esc(l.b)}:${esc(l.b_if)}`}</b>
      <span style="flex:1"></span>on <select class="ep">${ep(l.a, l.a_if)}${l.radio ? "" : ep(l.b, l.b_if)}</select>
      <select class="detail"><option value="auto">Decode protocol</option><option value="summary">Summary only</option><option value="full">Every layer</option></select></div>
    <div class="row" style="margin:2px 0"><input class="filter" style="flex:1" placeholder='BPF filter, e.g. "tcp port 179" — or pick a preset'></div>
    <div class="subtabs presets" style="margin:4px 0"></div>
    <div class="capbar" style="margin:4px 0 6px">
      <button class="primary go">● Capture</button><button class="stop" disabled>■ Stop</button>
      <span class="rec">● capturing</span><span class="muted count"></span><span style="flex:1"></span>
      <a class="export btn" download hidden title="Save exactly the packets this capture shows, as a .pcapng for Wireshark">⇩ Export these packets</a>
      <span class="sep"></span>
      <input class="secs" type="number" value="30" min="1" max="600" style="width:60px" aria-label="Seconds"> s <button class="pcap" title="A new capture of this link for the seconds beside it, straight into a .pcap file">⇩ Capture to .pcap</button>
      <button class="wshark" aria-haspopup="true" title="Watch this link live in Wireshark on your computer">Wireshark ▾</button></div>
    <div class="pkts" style="flex:1;height:auto"><div class="empty">Pick a preset and press Capture. Click a packet to expand the decoded protocol.</div></div></div>`;
  let ctl = null, count = 0, cid = null, cidEnd = null;
  const q = pcap => { const [node, iface] = $(".ep", el).value.split("|");
    return `/api/labs/${lab.id}/capture?node=${encodeURIComponent(node)}&iface=${encodeURIComponent(iface)}&filter=${encodeURIComponent($(".filter", el).value)}` +
      (pcap ? "&format=pcap&seconds=" + $(".secs", el).value : "&detail=" + $(".detail", el).value + (cid ? "&save=" + cid : "")); };
  // "Export these packets" (#817): the server writes each capture's packets to a pcapng as tshark prints them
  const exportLink = () => {
    const a = $(".export", el); a.hidden = !cid || !count;
    if (cid) { a.href = `/api/labs/${lab.id}/capture-file?id=${cid}&name=${encodeURIComponent(`${lab.id}-${cidEnd}`)}`;
      a.setAttribute("download", `${lab.id}-${cidEnd}.pcapng`); a.textContent = `⇩ Export these ${count} packets`; }
  };
  const stop = () => {
    if (ctl) ctl.abort(); ctl = null;
    $(".go", el).disabled = false; $(".stop", el).disabled = true; $(".stop", el).classList.remove("danger"); $(".rec", el).classList.remove("on");
  };
  const start = async () => {
    if (!lab.running) return alert("Start the lab first.");
    stop();
    const my = ctl = new AbortController();
    count = 0;
    cid = Array.from(crypto.getRandomValues(new Uint8Array(8)), b => b.toString(16).padStart(2, "0")).join("");
    cidEnd = $(".ep", el).value.replace("|", "-"); exportLink();
    $(".go", el).disabled = true; $(".stop", el).disabled = false; $(".stop", el).classList.add("danger"); $(".rec", el).classList.add("on");
    const box = $(".pkts", el); box.innerHTML = "";
    const summary = $(".detail", el).value === "summary";
    // Line by line (#339): a summary line starts a packet, the lines after it are its decode until the next
    // one. The decode has blank lines of its own (a payload's hex dump), so blank lines don't split packets;
    // tshark's banner is dropped line by line, not with the packet it shares a block with (packet 1).
    let buf = "", cur = null;
    const touched = new Set();
    const BANNER = /^(Running as user|Capturing on|\d+ packets? (captured|dropped))/;
    const add = ln => {
      const t = ln.trim();
      if (!t && (summary || !cur)) return;
      if (BANNER.test(t)) return;
      if (summary || PKT_RE.test(ln)) { cur = {d: pktCard(ln), lines: [ln]}; box.appendChild(cur.d); count++; return; }
      if (!cur) { box.appendChild(pktCard(ln)); return; }   // a message from tshark before any packet
      cur.lines.push(ln); touched.add(cur);
    };
    const detail = c => {   // a packet's decode, under its summary
      const txt = c.lines.slice(1).join("\n").replace(/^\s*\n/, "").replace(/\s+$/, "");
      let pre = $("pre", c.d);
      if (!txt) return;
      if (!pre) { pre = document.createElement("pre"); c.d.appendChild(pre); }
      pre.textContent = txt;
    };
    const flush = all => {
      const parts = buf.split("\n"); buf = all ? "" : parts.pop();
      if (all && parts.length && !parts[parts.length - 1]) parts.pop();
      const near = box.scrollHeight - box.scrollTop - box.clientHeight < 80;
      parts.forEach(add);
      touched.forEach(detail); touched.clear();
      while (box.children.length > 1500) box.firstChild.remove();
      if (near) box.scrollTop = box.scrollHeight;
      $(".count", el).textContent = `${count} packets`;
      exportLink();
    };
    try {
      const r = await fetch(q(false), {signal: my.signal});
      const rd = r.body.getReader(), dec = new TextDecoder();
      for (;;) { const {value, done} = await rd.read(); if (done) break; buf += dec.decode(value, {stream: true}); flush(false); }
      flush(true);
    } catch (e) { if (e.name !== "AbortError") box.insertAdjacentHTML("beforeend", `<pre>${esc(e.message)}</pre>`); }
    if (ctl === my) stop();
  };
  // the preset chip that is lit is the one whose filter is in the box: typing another filter unlights it (#339)
  const litPreset = () => $$(".presets button[data-f]", el).forEach(b => b.classList.toggle("on", b.dataset.f === $(".filter", el).value.trim()));
  const pick = f => { $(".filter", el).value = f; litPreset(); if (ctl) start(); };
  let more = null;
  const closeMore = () => { if (more) { more.remove(); more = null; document.removeEventListener("mousedown", outside, true); } };
  const outside = e => { if (more && !more.contains(e.target) && !e.target.closest(".presets .more")) closeMore(); };
  const openMore = btn => {
    closeMore();
    const {more: rest} = CAPTURE_PRESETS.rank(lab);
    more = document.createElement("div"); more.className = "menu capmore";
    more.innerHTML = `<input class="capsearch" placeholder="Search presets…" aria-label="Search presets">
      <div class="capgroups">${CAPTURE_PRESETS.groups().map(g => { const ps = rest.filter(p => p.group === g);
        return ps.length ? `<div class="capgroup"><div class="capgroup-h">${esc(g)}</div><div class="capgroup-b">${ps.map(presetChip).join("")}</div></div>` : ""; }).join("")}</div>`;
    document.body.appendChild(more);
    const r = btn.getBoundingClientRect();
    more.style.left = Math.max(8, Math.min(r.left, innerWidth - more.offsetWidth - 8)) + "px";
    more.style.top = Math.max(8, Math.min(r.bottom + 4, innerHeight - more.offsetHeight - 8)) + "px";
    const search = $(".capsearch", more);
    search.oninput = () => { const q = search.value.trim().toLowerCase();
      $$(".capgroup", more).forEach(g => { let any = false;
        $$("button", g).forEach(b => { const p = CAPTURE_PRESETS.byName(b.dataset.name);
          const hit = !q || [p.name, p.glossary, (GLOSSARY[p.glossary] || {}).expansion, ...(p.aliases || []), p.explain, p.filter].some(x => x && String(x).toLowerCase().includes(q));
          b.hidden = !hit; any ||= hit; });
        g.hidden = !any; }); };
    search.onkeydown = e => { if (e.key === "Escape") closeMore();
      if (e.key === "Enter") { const b = $$("button", more).find(x => !x.hidden); if (b) b.click(); } };
    more.onclick = e => { const b = e.target.closest("button[data-name]"); if (!b) return;
      // the picked one joins the row (before Everything), lit, so the learner sees what is on
      const row = $(".presets", el);
      if (!$(`button[data-name="${CSS.escape(b.dataset.name)}"]`, row)) {
        const chip = document.createElement("span"); chip.innerHTML = presetChip(CAPTURE_PRESETS.byName(b.dataset.name));
        row.insertBefore(chip.firstChild, $('button[data-name="Everything"]', row) || $(".more", row));
      }
      const f = b.dataset.f; closeMore(); pick(f); };
    document.addEventListener("mousedown", outside, true);
    search.focus();
  };
  CAPTURE_PRESETS.ready.then(() => {
    const row = $(".presets", el);
    row.innerHTML = CAPTURE_PRESETS.rank(lab).own.map(presetChip).join("") + '<button class="more" aria-haspopup="true" title="Every other protocol, by area">More ▾</button>';
    litPreset();
  });
  $(".presets", el).onclick = e => { const b = e.target.closest("button"); if (!b) return;
    if (b.classList.contains("more")) return more ? closeMore() : openMore(b);
    if (b.dataset.f !== undefined) pick(b.dataset.f); };
  $(".filter", el).oninput = litPreset;
  $(".go", el).onclick = start;
  $(".stop", el).onclick = stop;
  if (params.filter !== undefined) { $(".filter", el).value = params.filter; litPreset(); }
  if (params.go) start();
  $(".pcap", el).onclick = () => { if (!lab.running) return alert("Start the lab first."); window.location = q(true); };
  // Wireshark ▾ (#817): the packetflix link only works with Wireshark and Edgeshark's plugin installed, and a
  // browser can't tell whether they are, so the popover says what each way needs and offers the other.
  let wsMenu = null;
  const closeWs = () => { if (wsMenu) { wsMenu.remove(); wsMenu = null; document.removeEventListener("mousedown", wsOutside, true); } };
  const wsOutside = e => { if (wsMenu && !wsMenu.contains(e.target) && !e.target.closest(".wshark")) closeWs(); };
  $(".wshark", el).onclick = async e => {
    if (wsMenu) return closeWs();
    const btn = e.currentTarget, [node, iface] = $(".ep", el).value.split("|");
    let r = null; try { r = await api(`/labs/${lab.id}/wireshark?node=${encodeURIComponent(node)}&iface=${encodeURIComponent(iface)}`); } catch { /* lab not loaded on the server */ }
    const cmd = (label, text) => `<div class="wsh-l">${label}</div><div class="wsh-cmd"><code>${esc(text)}</code><button class="copy" data-t="${esc(text)}" title="Copy">Copy</button></div>`;
    wsMenu = document.createElement("div"); wsMenu.className = "menu wsmenu";
    wsMenu.innerHTML = `<div class="hdr">Watch ${esc(node)}:${esc(iface)} live in Wireshark</div>
      <div class="wsh-step"><a class="primary btn" href="${esc(pflix(node, iface))}">Open in Wireshark ↗</a>
        <div class="muted">Needs <a href="https://www.wireshark.org/download.html" target="_blank" rel="noopener">Wireshark</a> and
        <a href="https://edgeshark.siemens.io/" target="_blank" rel="noopener">Edgeshark</a>'s capture plugin and link handler on this
        computer. If nothing opens, they aren't installed: use a terminal instead.</div></div>
      ${r ? `<div class="wsh-step">${cmd("From a terminal on your Mac (PYITE in its Lima VM, Wireshark installed):", r.lima)}
        ${cmd("From another computer, through SSH to the machine running PYITE:", r.ssh)}
        <div class="muted">containerlab's own capture, streamed into Wireshark; Ctrl-C ends it.</div></div>` : ""}
      <div class="wsh-step muted">No Wireshark? It's free and open source:
        <a href="https://www.wireshark.org/download.html" target="_blank" rel="noopener">wireshark.org/download</a>.
        Or capture here and use <b>⇩ Export these packets</b> to open them in Wireshark later.</div>`;
    document.body.appendChild(wsMenu);
    const b = btn.getBoundingClientRect();
    wsMenu.style.left = Math.max(8, Math.min(b.right - wsMenu.offsetWidth, innerWidth - wsMenu.offsetWidth - 8)) + "px";
    wsMenu.style.top = Math.max(8, Math.min(b.bottom + 4, innerHeight - wsMenu.offsetHeight - 8)) + "px";
    wsMenu.onclick = ev => { const c = ev.target.closest(".copy"); if (!c) return;
      navigator.clipboard.writeText(c.dataset.t).then(() => { c.textContent = "Copied"; setTimeout(() => { c.textContent = "Copy"; }, 1500); }, () => {}); };
    document.addEventListener("mousedown", wsOutside, true);
  };
  return {dispose: () => { stop(); closeMore(); closeWs(); }};
};

// =====================================================================================
// Checks and tests panels
// =====================================================================================
components.checks = (params, el) => {
  // footer: this learner's progress on the lab, and "Mark lab as done"
  const foot = () => {
    const f = $(".ckfoot", el); if (!f || !lab) return;
    if (!PROFILE) { f.innerHTML = `<span class="muted">Choose who's learning (👤, top right) to keep track of your progress.</span><span class="spacer"></span>${nextLabBtn()}`;
      const nx = $(".nextlab", f); if (nx) nx.onclick = nextLab; return; }
    const r = labRec(lab.id), sum = LABS.find(l => l.id === lab.id) || {id: lab.id, tasks: 0}, st = labStatus(sum);
    const total = r.total ?? sum.tasks ?? 0;
    f.innerHTML = `<b>${st.k === "done" ? "✓ Done" : total ? `Progress: ${Math.min((r.tasks || []).length, total)}/${total} tasks` : "Progress"}</b>
      ${r.assisted ? '<span class="muted">· solution applied: checks don\'t count toward progress until you start the lab again</span>' : ""}
      <span class="spacer"></span>${r.done ? '<button class="undo">Not done yet</button>' : '<button class="mark">Mark lab as done</button>'}${nextLabBtn()}`;
    const m = $(".mark", f), u = $(".undo", f), nx = $(".nextlab", f);
    if (nx) nx.onclick = nextLab;
    if (m) m.onclick = () => setLabDone(true);
    if (u) u.onclick = () => setLabDone(false);
  };
  const shell = body => { el.innerHTML = `<div class="panel">${body}<div class="ckfoot row"></div></div>`; foot(); };
  const intro = () => {
    shell(!lab.checks.length ? '<div class="empty">This lab has no automated checks.</div>'
      : `<div class="row" style="margin-top:0"><button class="primary go">Run checks</button><span class="muted">${lab.checks.length} checks</span></div>` +
        lab.checks.map(c => `<div class="check"><b class="muted">·</b> [${esc(c.node)}] ${esc(c.name)}${c.defense_test ? `<span class="dtag" title="This check runs the defense test (${esc(c.defense_test)}) again first, then looks: it passes when your defense holds">⚠ re-runs the defense test</span>` : ""}</div>`).join(""));
    const g = $(".go", el); if (g) g.onclick = run;
  };
  const run = async () => {
    // a check with wait: retries while a slow protocol converges (FRR IS-IS: about 30 s, Q75)
    const slow = Math.max(0, ...lab.checks.map(c => +c.wait || 0));
    el.innerHTML = `<div class="panel"><div class="empty">Running checks…${slow ? ` A check that fails at first is tried again for up to ${slow} s, while the routers converge.` : ""}</div></div>`;
    try {
      const out = await post(`/labs/${lab.id}/check`, withProfile());
      const res = out.results;
      if (out.progress) { PROGRESS.labs[pkey(lab.id)] = out.progress; refreshProgressViews(); }
      const passed = res.filter(r => r.ok).length;
      shell(`<div class="row" style="margin-top:0"><button class="primary go">Run again</button><b>${passed}/${res.length} passed</b></div>` +
        res.map((r, i) => `<div class="check"><b class="${r.ok ? "ok" : "bad"}">${r.ok ? "PASS" : "FAIL"}</b> [${esc(r.node)}] ${esc(r.name)}${(lab.checks[i] || {}).defense_test ? `<span class="dtag" title="The defense test ran again first: ${r.ok ? "your defense held" : "it still gets through"}">${r.ok ? "⚠ defense test: held" : "⚠ defense test: got through"}</span>` : ""}
          ${r.ok ? "" : `<div class="muted">${esc(r.detail)}</div>${r.hint ? `<div>Hint: ${esc(r.hint)}</div>` : ""}
          <details><summary class="muted">output of <code>${esc(r.cmd)}</code></summary><pre>${esc(r.output)}</pre></details>`}</div>`).join(""));
      $(".go", el).onclick = run;
    } catch (e) { el.innerHTML = `<div class="panel"><pre>${esc(e.message)}</pre></div>`; }
  };
  intro();
  progressHooks.add(foot);
  return {dispose: () => progressHooks.delete(foot)};
};

async function highlightPath(src, text) {
  if (!cy) return false;
  if (!addrMap) addrMap = await api(`/labs/${lab.id}/addrs`).catch(() => ({}));
  const hops = [];
  for (const line of text.split("\n")) {
    const m = line.match(/^\s*(\d+)\s+(?:\S+\s+\()?([0-9a-fA-F.:]+[0-9a-fA-F])\)?/);
    if (m && addrMap[m[2]]) hops.push({n: +m[1], ...addrMap[m[2]]});
  }
  const seq = [{node: src}];
  for (const h of hops) if (h.node !== seq[seq.length - 1].node) seq.push(h);
  cy.elements().removeClass("path");
  if (seq.length < 2) return false;
  cy.getElementById(src).addClass("path");
  for (let i = 1; i < seq.length; i++) {
    const a = seq[i - 1].node, b = seq[i].node, norm = (seq[i].iface || "").replace("ethernet-", "e").replace("/", "-").replace(/\.\d+$/, "");
    const edges = cy.edges(".link").filter(e => [e.source().id(), e.target().id()].sort().join() === [a, b].sort().join());
    const exact = edges.filter(e => (e.source().id() === b ? e.data("sl") : e.data("tl")) === norm);
    const e = (exact.length ? exact : edges)[0];
    cy.getElementById(b).addClass("path");
    if (e) { e.addClass("path"); e.data("hop", `hop ${i}`); }
  }
  const b = T(".clearSel"); if (b) b.style.display = "";
  return true;
}

// Runs live on the server (labctl/pyite/runs.py): they keep going when the panel is closed or another test is
// started, and every one can be stopped from the run list.
let selectedRun = null;
const hiddenRuns = new Set();   // runs cleared from the list; kept across panel rebuilds
const RUN_ICON = {running: "●", done: "✓", stopped: "■"};
components.tests = (params, el) => {
  const opts = lab.nodes.map(n => `<option>${esc(n.id)}</option>`).join("");
  const firstHost = (lab.nodes.find(n => n.kind === "host") || lab.nodes[0]).id;
  const quick = [["Ping", "ping -c5 -i0.2 {dst}"], ["Traceroute", "traceroute -n -q1 -w1 {dst}"], ["Steady ping 60s", "ping -i0.05 -c1200 {dst} | tail -3"],
    ["Web", "nf-traffic web {dst} 10"], ["Port probe", "nf-traffic probe {dst} tcp:22,tcp:80,tcp:443,udp:53"], ["iperf 5M", "nf-traffic iperf {dst} 5M 10"],
    ["Client mix 60s", "nf-traffic mix {dst} 60 && sleep 60"]];
  el.innerHTML = `<div class="panel tests">
    <div class="runbox" style="display:none">
      <div class="row runhead" style="margin-top:0"><h3 style="margin:0;flex:1">Runs</h3><button class="stopall danger" style="display:none">■ Stop all</button><button class="clear" title="Remove finished runs from this list">Clear finished</button></div>
      <div class="runs"></div>
      <pre class="testout"></pre>
    </div>
    ${(lab.tests || []).length ? `<h3 style="margin:0 0 4px">Lab scenarios</h3>` + lab.tests.map((t, i) =>
      `<div class="test${t.defense_test ? " defense" : ""}"><div class="row" style="margin:0"><b style="flex:1">${esc(t.name)}${t.defense_test ? '<span class="dtag" title="This tests your defense with traffic inside this lab only">⚠ defense test</span>' : ""}</b><span class="pill">${esc(t.node)}</span><button data-t="${i}"${t.defense_test ? ' title="Test your defense inside this lab"' : ""}>${t.defense_test ? "Test your defense" : "Run"}</button></div>
       ${t.description ? `<div class="desc">${esc(t.description)}</div>` : ""}<code class="muted">${esc(t.cmd)}</code></div>`).join("") : ""}
    <h3 style="margin:12px 0 4px">Your own</h3>
    <div class="row" style="margin-top:0">From <select class="src">${opts}</select> to <input class="dst" style="flex:1" placeholder="destination IP"></div>
    <div class="subtabs">${quick.map(([n, c]) => `<button data-c="${esc(c)}" class="qt">${esc(n)}</button>`).join("")}</div>
    <div class="row"><input class="cmd" style="flex:1" placeholder="any command or script on the source node"><button class="primary go">Run</button></div>
    <p class="muted">Runs keep going if you close this panel or start another; stop any of them from the list at the top. Flows light up on the topology while tests run; traceroute paths are highlighted.</p></div>`;
  $(".src", el).value = firstHost;
  const out = $(".testout", el), list = $(".runs", el);
  let runs = [], shownFrom = 0, shownId = null, traced = new Set(), timer = null, alive = true;

  const start = async (node, cmd, name = "", trace = false) => {
    if (!cmd) return;
    if (!lab.running) return alert("Start the lab first.");
    try {
      const r = await post(`/labs/${lab.id}/runs`, {node, cmd, name, trace: trace || /traceroute|tracepath/.test(cmd)});
      selectedRun = r.id;
      poll();
    } catch (e) { alert(e.message); }
  };
  const stop = async id => { try { await post(`/labs/${lab.id}/runs/${id}/stop`); } catch (e) { alert(e.message); } poll(); };

  const renderList = () => {
    const shown = runs.filter(r => !hiddenRuns.has(r.id));
    $(".runbox", el).style.display = shown.length ? "" : "none";
    const running = shown.filter(r => r.state === "running");
    $(".stopall", el).style.display = running.length > 1 ? "" : "none";
    list.innerHTML = shown.map(r => `<div class="runrow ${r.state} ${r.id === selectedRun ? "sel" : ""}" data-id="${esc(r.id)}"
        title="Click to show this run's output">
        <span class="st ${r.state}${r.state === "done" && r.rc ? " bad" : ""}">${RUN_ICON[r.state]}</span>
        <span class="pill">${esc(r.node)}</span>
        <span class="what">${esc(r.name || r.cmd)}</span>
        <span class="muted el">${r.state === "running" ? fmtSecs(r.elapsed) : r.state === "done" ? (r.rc ? `exit ${r.rc}` : "done") : "stopped"}</span>
        ${r.state === "running" ? `<button class="danger stop1" data-id="${esc(r.id)}" title="Stop this run on ${esc(r.node)}">■ Stop</button>` : ""}
      </div>`).join("");
    $$(".runrow", list).forEach(row => row.onclick = e => { if (!e.target.closest("button")) { selectedRun = row.dataset.id; poll(); } });
    $$(".stop1", list).forEach(b => b.onclick = () => stop(b.dataset.id));
    // a scenario that is running shows Stop instead of Run
    $$("[data-t]", el).forEach(b => {
      const t = lab.tests[+b.dataset.t];
      const r = runs.find(r => r.state === "running" && r.name === t.name && r.node === t.node);
      b.textContent = r ? "■ Stop" : t.defense_test ? "Test your defense" : "Run"; b.classList.toggle("danger", !!r); b.dataset.run = r ? r.id : "";
    });
  };

  const poll = async () => {
    clearTimeout(timer);
    if (!alive) return;
    try {
      runs = await api(`/labs/${lab.id}/runs`);
      if (selectedRun && !runs.some(r => r.id === selectedRun)) selectedRun = null;
      if (!selectedRun) selectedRun = (runs.find(r => !hiddenRuns.has(r.id)) || {}).id || null;
      renderList();
      if (selectedRun) {
        if (shownId !== selectedRun) { shownId = selectedRun; shownFrom = 0; out.textContent = ""; }
        const d = await api(`/labs/${lab.id}/runs/${encodeURIComponent(selectedRun)}?since=${shownFrom}`);
        if (shownFrom === 0) out.textContent = `${d.node}$ ${d.cmd}\n`;
        const atBottom = out.scrollTop + out.clientHeight >= out.scrollHeight - 20;
        out.textContent += d.out; shownFrom = d.size;
        if (atBottom) out.scrollTop = out.scrollHeight;
        if (d.trace && d.state === "done" && !traced.has(d.id)) {
          traced.add(d.id);
          out.textContent += (await highlightPath(d.node, out.textContent)) ? "\n[path highlighted on the topology]" : "\n[could not map hops to lab nodes]";
        }
      }
    } catch (e) { /* lab stopping or server restarting: try again on the next tick */ }
    timer = setTimeout(poll, runs.some(r => r.state === "running") ? 800 : 4000);
  };

  $$(".qt", el).forEach(b => b.onclick = () => {
    const dst = $(".dst", el).value.trim(); if (!dst) return alert("Enter a destination IP first.");
    $(".cmd", el).value = b.dataset.c.replaceAll("{dst}", dst); start($(".src", el).value, $(".cmd", el).value);
  });
  $$("[data-t]", el).forEach(b => b.onclick = () => {
    if (b.dataset.run) return stop(b.dataset.run);
    const t = lab.tests[+b.dataset.t];
    if (t.record && lab.running) recordData(parseDur(t.record)).catch(() => {});   // ICD §8.7: keep this test's packets in History
    start(t.node, t.cmd, t.name, t.trace);
  });
  $(".go", el).onclick = () => start($(".src", el).value, $(".cmd", el).value.trim());
  $(".cmd", el).onkeydown = e => e.key === "Enter" && $(".go", el).click();
  $(".stopall", el).onclick = () => runs.filter(r => r.state === "running").forEach(r => stop(r.id));
  $(".clear", el).onclick = () => { runs.filter(r => r.state !== "running").forEach(r => hiddenRuns.add(r.id)); if (hiddenRuns.has(selectedRun)) selectedRun = null; renderList(); };
  poll();
  return {dispose: () => { alive = false; clearTimeout(timer); }};
};
const fmtSecs = s => s < 60 ? `${Math.round(s)}s` : `${Math.floor(s / 60)}m ${String(Math.round(s % 60)).padStart(2, "0")}s`;

// =====================================================================================
// Lab web pages (webproxy.py): Grafana, Prometheus or a learner's own
// server inside a node, declared in lab.yaml `web:`. Each opens in its own browser tab on its own origin
// (<lab>--<node>--<port>.localhost:8081), never framed in PYITE, and only while the topology is up.
// =====================================================================================
const webHooks = new Set();   // refresh callbacks of rendered web buttons, run by updateState
const webPages = node => ((lab && lab.web) || []).filter(w => !node || w.node === node);
// a page by the name its workbook link uses: the node, or the Service's name for a Kubernetes Service page
const webByRef = (ref, port) => ((lab && lab.web) || []).find(w => (w.ref || w.node) === ref && String(w.port) === String(port));
const webWhere = w => w.service ? `Service ${w.service} port ${w.port} in ${w.node}` : `${w.node} port ${w.port}`;
function webUrl(w, host = location.hostname, proto = location.protocol) {
  const local = ["localhost", "127.0.0.1", "[::1]"].includes(host);
  return local || w.fixed_origin || !w.alt_port ? w.url : `${proto}//${host}:${w.alt_port}${w.path}`;
}
function openWeb(w) {
  if (!lab.topo_up) return alert("Start the lab first: its web pages open while it runs.");
  // *.localhost names reach the VM when the UI is on localhost (the Mac, a tunnel, Windows' localhost relay);
  // opened by the VM's own name (Windows: pyite.mshome.net), a page has a port of its own on that name
  // instead, unless the lab set the page's origin as an issuer or redirect URI (fixed_origin, #1565): that
  // page always opens at the origin the lab was told
  const win = window.open(webUrl(w), w.window);
  try { if (win) win.opener = null; } catch {}   // the lab page gets no handle on the UI's window
}
const webButton = (w, text) => `<button class="webbtn" data-node="${esc(w.ref || w.node)}" data-port="${w.port}"
  title="${esc(w.label)}: ${esc(webWhere(w))}, opens in a new tab">${esc(text || w.label)} ↗</button>`;
// buttons inside el open their page and are greyed while the lab is stopped; returns the refresh callback
function wireWeb(el) {
  const find = b => webByRef(b.dataset.node, b.dataset.port);
  const refresh = () => $$(".webbtn", el).forEach(b => {
    const w = find(b);
    b.disabled = !w || !lab.topo_up;
    b.title = !w ? `web:${b.dataset.node}:${b.dataset.port} is not declared in this lab's web: list`
      : lab.topo_up ? `${w.label}: ${webWhere(w)}, opens in a new tab` : `${w.label} opens while the lab runs: press Start first`;
  });
  $$(".webbtn", el).forEach(b => b.onclick = () => { const w = find(b); if (w) openWeb(w); });
  refresh();
  return refresh;
}
// Workbook links [Open Grafana](web:monitor:3000) become buttons (WORKBOOK_ICD §5.5)
marked.use({renderer: {link(href, title, text) {
  const m = /^web:([^:\s]+):(\d+)$/.exec(href || "");
  if (!m) return false;
  return `<button class="webbtn" data-node="${esc(m[1])}" data-port="${m[2]}">${text} ↗</button>`;
}}});

// Lab and module ids in workbooks link to them (user, Dec 15): `platform-linux-stack`, an old id kept in
// aliases:, or a module folder like `05-tcp` becomes a link with the title (and progress) as its tooltip.
// Only an exact match turns into a link, so commands and file names in code spans are left alone.
const labRef = id => {
  if (!/^[a-z0-9][a-z0-9.-]*$/.test(id)) return null;
  const l = ALL_LABS.find(x => x.id === id) || ALL_LABS.find(x => (x.aliases || []).includes(id));
  if (l) { const st = PROFILE ? labStatus(l) : null;
    return {href: `#${l.id}`, tip: `${l.title}${l.type === "reading" ? " (reading)" : ""}${st && st.text ? " · " + st.text : ""}`, cls: st ? st.k : ""}; }
  // a series id (`switching-vlans`) opens its first lab (Gitea #877)
  const ss = ALL_LABS.filter(x => x.series && x.series.id === id).sort((a, b) => (a.series.step || 0) - (b.series.step || 0));
  if (ss.length) return {href: `#${ss[0].id}`, tip: `Series: ${ss[0].series.title} (${ss.length} labs)`, cls: "mod"};
  // a module key, or an old one kept in its aliases (`06-ospf` after ADR-0017 named it `ospf`)
  const ls = ALL_LABS.filter(x => x.module === id || (x.module_aliases || []).includes(id));
  if (ls.length) return {href: `#${ls[0].id}`, tip: `Module: ${modName(ls[0].module, ls)} (${ls.length} labs)`, cls: "mod"};
  return null;
};
marked.use({renderer: {codespan(code) {
  const raw = typeof code === "object" ? code.text : code;          // marked 12+ passes a token
  const r = labRef(String(raw).replace(/&#39;|&quot;|&amp;/g, ""));
  return r ? `<a class="lablink ${r.cls}" href="${r.href}" title="${esc(r.tip)}"><code>${raw}</code></a>` : false;
}}});

// Math in workbooks: $$…$$ on its own lines (display) and $…$ inline, drawn by KaTeX (ICD §4.3).
// Inline follows Pandoc's rule so prices don't turn into math: no space just inside either $, and no digit
// right after the closing one. If KaTeX didn't load, the TeX source shows as code.
const TEX = (src, display) => {
  try { if (window.katex) return katex.renderToString(src, {displayMode: display, throwOnError: false}); } catch (e) { /* drawn as code */ }
  return display ? `<pre class="tex"><code>${esc(src)}</code></pre>` : `<code class="tex">${esc(src)}</code>`;
};
const MATH_BLOCK = /^ {0,3}\$\$([\s\S]+?)\$\$[ \t]*(?:\n+|$)/, MATH_INLINE = /^\$(?!\s)((?:\\\$|[^$\n])+?)(?<!\s)\$(?!\d)/;
marked.use({extensions: [
  {name: "mathBlock", level: "block", start: s => s.match(/(^|\n) {0,3}\$\$/)?.index,
    tokenizer(s) { const m = MATH_BLOCK.exec(s); if (m) return {type: "mathBlock", raw: m[0], text: m[1].trim()}; },
    renderer: t => `<div class="math">${TEX(t.text, true)}</div>`},
  {name: "mathInline", level: "inline", start: s => s.indexOf("$") < 0 ? undefined : s.indexOf("$"),
    tokenizer(s) { const m = MATH_INLINE.exec(s); if (m) return {type: "mathInline", raw: m[0], text: m[1]}; },
    renderer: t => TEX(t.text, false)},
]});

// =====================================================================================
// Workbook: markdown + "show in action" cards + "paste to node" on code blocks
// =====================================================================================
const SHOW_SPECS = [], DIAGRAMS = [], VENDORS = [];
const NO_PASTE = new Set(["show", "console", "text", "yaml", "yml", "json", "plain", "output"]);
marked.use({renderer: {code(code, info) {
  const words = (info || "").trim().split(/\s+/).filter(Boolean), lang = words[0] || "";
  if (lang === "mermaid") return `<div class="diagram" data-diagram="${DIAGRAMS.push(code) - 1}"></div>`;
  // ```quiz: a "Check your understanding" card (ICD §6.7, quiz.js wires its own clicks)
  if (lang === "quiz") return QUIZ.html(code);
  // ```figure: packet headers and encapsulation stacks drawn from YAML (ICD §6.6, figure.js)
  if (lang === "figure") {
    try { return `<div class="figure">${FIGURE.svg(jsyaml.load(code))}</div>`; }
    catch (e) { return `<div class="figure err"><div class="muted">figure error: ${esc(String(e.message || e).split("\n")[0])}</div><pre><code>${esc(code)}</code></pre></div>`; }
  }
  // ```play steps drive Play lab (ICD §6.5); hidden when reading normally
  if (lang === "play") return `<div class="playstep" hidden data-src="${esc(code)}"></div>`;
  // ```vendors right after a command block: the same step on other vendors' gear, shown as tabs (ICD §5.4)
  if (lang === "vendors") {
    let v; try { v = jsyaml.load(code) || {}; } catch (e) { return `<pre>vendors block error: ${esc(e.message)}</pre>`; }
    return `<div class="vendors" data-vendors="${VENDORS.push(v) - 1}"></div>`;
  }
  if (lang === "show") {
    let spec; try { spec = jsyaml.load(code) || {}; } catch (e) { return `<pre>show block error: ${esc(e.message)}</pre>`; }
    const i = SHOW_SPECS.push(spec) - 1;
    if (spec.engine) return engineCardHtml(spec, i, SHOW_SPECS);   // computed steps and what-if (engine-card.js)
    if (spec.stage) return stageCardHtml(spec, i, SHOW_SPECS);   // its own small topology (stage.js)
    if (spec.scene) return sceneCardHtml(spec, i, SHOW_SPECS);   // a picture that is not a network (scene.js)
    return `<div class="show" data-show="${i}"><div class="t">▶ ${esc(spec.title || "Show in action")}</div>
      ${spec.text ? `<div class="muted">${esc(VIDEO_MODE && spec.video_text || spec.text)}</div>` : ""}
      <div class="row">${spec.live ? `<button data-mode="live">▶ Live</button>` : ""}${spec.simulate ? `<button data-mode="sim">▶ Simulate</button>` : ""}
      <button data-mode="stop" disabled>■ Stop</button>${spec.simulate && !SIMSTEPS.isSteps(spec) ? ANIM.menu() : ""}<span class="status"></span></div>${SIMSTEPS.isSteps(spec) ? `<div class="simsteps" hidden></div>` : ""}</div>`;
  }
  // ```on:r1  or ```cli r1 pins the target node; otherwise it is guessed from the surrounding text
  const pin = words.map(w => w.replace(/^on:/, "")).find(w => lab && lab.nodes.some(n => n.id === w)) || "";
  return `<div class="codeblock" data-pin="${esc(pin)}" data-lang="${esc(lang)}" data-nopaste="${NO_PASTE.has(lang) ? 1 : ""}"><pre><code>${esc(code)}</code></pre></div>`;
}}});

// ```mermaid blocks: drawn with the UI's theme colours, redrawn when the Display theme changes
let diagramSeq = 0;
// Mermaid parses labels as Markdown, so "www.pyite.lab", "admin@x.lab" or "http://…" become links it
// can't draw ("Unsupported markdown: link"). Writing dots and "://" as Mermaid entities draws the same
// characters without the auto-link: in quoted labels, |edge labels| and state transition labels.
const mmdEsc = s => s.replace(/\./g, "#46;").replace(/:\/\//g, "#58;//");
// Mermaid reads a label as Markdown: one that starts like a list or quote ("1. a<br/>b", "> max", "+ add")
// renders as "Unsupported markdown: list". A backslash before that first marker keeps it plain text (#1418).
const mmdLabel = q => {
  const k = q.match(/^"(\d+[.)]|[-+*>]) /);
  return k ? '"' + k[1].replace(/[.)\-+*>]$/, "\\$&") + " " + mmdEsc(q.slice(k[0].length)) : mmdEsc(q);
};
const mmdSafe = src => src.replace(/"[^"\n]*"/g, mmdLabel).replace(/\|[^|"\n]*\|/g, mmdEsc)
  .replace(/^(\s*\S+\s*-->\s*\S+\s*:)(.*)$/gm, (m, head, label) => head + mmdEsc(label));
const renderDiagrams = async root => {
  if (!window.mermaid) return;
  mermaid.initialize({startOnLoad: false, securityLevel: "strict", theme: "base", fontFamily: "inherit",
    packet: {bitWidth: 16, rowHeight: 34},   // a 32-bit header row fits a workbook column
    // Mermaid spaces participants ~200px apart; tighter spacing keeps 4-5 participants inside a column.
    // Long message labels still widen the gap they need.
    sequence: {width: 96, actorMargin: 24, boxMargin: 6, noteMargin: 8, messageMargin: 32, mirrorActors: false},
    themeVariables: {darkMode: dark(), background: css("--panel"), primaryColor: css("--code"), primaryTextColor: css("--ink"),
      primaryBorderColor: css("--edge"), lineColor: css("--muted"), textColor: css("--ink"), secondaryColor: css("--bg"),
      tertiaryColor: css("--panel"), noteBkgColor: css("--bg"), noteTextColor: css("--ink"), noteBorderColor: css("--line"),
      actorBkg: css("--code"), actorBorder: css("--edge"), actorTextColor: css("--ink"), signalColor: css("--ink"),
      signalTextColor: css("--ink"), labelBoxBkgColor: css("--code"), labelTextColor: css("--ink")}});
  for (const div of $$(".diagram", root)) {
    const src = div.dataset.src || DIAGRAMS[+div.dataset.diagram] || ""; div.dataset.src = src;
    const id = `nf-mmd-${++diagramSeq}`;
    try {
      div.innerHTML = (await mermaid.render(id, mmdSafe(src))).svg; div.classList.remove("err");
      // Shrink to fit the column, but not below 75%: past that the text is unreadable, so scroll instead.
      const svg = div.querySelector("svg"), w = svg?.viewBox?.baseVal?.width;
      if (w) svg.style.minWidth = `${Math.round(w * 0.75)}px`;
    }
    catch (e) {
      for (const stray of [document.getElementById(id), document.getElementById("d" + id)]) if (stray) stray.remove();
      div.classList.add("err");
      div.innerHTML = `<div class="muted">diagram error: ${esc(String(e.message || e).split("\n")[0])}</div><pre><code>${esc(src)}</code></pre>`;
    }
  }
};

// ---------------------------------------------------------------- glossary (ICD §6.4)
// glossary.yaml explains each acronym for a first-timer. Terms in workbook prose get a dotted
// underline, and hovering (or focusing) one shows its entry. Code, links, headings and diagrams are left alone.
let KNOWN_LABS = new Map(), GLOSSARY = {}, GLOSSARY_RE = null;
const glossaryReady = fetch("glossary.yaml?v=3").then(r => r.ok ? r.text() : "").then(txt => {
  GLOSSARY = (txt && jsyaml.load(txt)) || {};
  const terms = Object.keys(GLOSSARY).sort((a, b) => b.length - a.length).map(x => x.replace(/[-.]/g, "\\$&"));
  if (terms.length) GLOSSARY_RE = new RegExp(`(?<![\\w-])(${terms.join("|")})(s?)(?![\\w-])`, "g");
}).catch(() => {});
const GLOSSARY_SKIP = "pre, code, a, h1, h2, h3, h4, .diagram, .figure, .show, .engcard, .run, abbr, button, select, textarea";
const glossarize = root => {
  if (!GLOSSARY_RE) return;
  const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {acceptNode: n =>
    n.parentElement.closest(GLOSSARY_SKIP) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT});
  const nodes = []; for (let n; (n = walk.nextNode());) { GLOSSARY_RE.lastIndex = 0; if (GLOSSARY_RE.test(n.data)) nodes.push(n); }
  for (const n of nodes) {
    GLOSSARY_RE.lastIndex = 0;
    const html = esc(n.data).replace(GLOSSARY_RE, (m, term, s) => `<abbr class="gl" tabindex="0" data-term="${term}">${term}</abbr>${s}`);
    const span = document.createElement("span"); span.innerHTML = html;
    n.replaceWith(...span.childNodes);
  }
};
const glossTip = document.createElement("div"); glossTip.className = "gl-tip"; glossTip.hidden = true;
document.body.appendChild(glossTip);
let glossHide = null;
// A term can mean something else in another subject (CO: Color-Only in networking, Central Office in
// telephony): `senses:` holds the meaning per area id, and the open lab's area picks it (ICD §6.4).
const glossEntry = term => { const g = GLOSSARY[term]; return g && ((g.senses || {})[lab?.area] || g); };
// Letters can also have several meanings in one subject (CE: Customer Edge in MPLS VPNs, Congestion
// Experienced in ECN): `meanings:` lists them, with `module:`/`tags:` hints. The open lab's module or
// tags pick one, as core.glossary_meaning does; with no single match (null) the tip lists them all.
const glossList = v => v == null ? [] : (Array.isArray(v) ? v : [v]).map(String);
const glossPick = g => {
  const ms = (g.meanings || []).filter(m => m && typeof m === "object");
  if (!ms.length) return g;
  const mod = String(lab?.module || ""), last = mod.split(".").pop();
  const names = new Set([mod, last, last.replace(/^\d+-/, "")]), tags = new Set(lab?.tags || []);
  const hit = ms.filter(m => glossList(m.module).some(x => names.has(x)) || glossList(m.tags).some(x => tags.has(x)));
  return hit.length === 1 ? {...hit[0], others: ms.filter(m => m !== hit[0])} : null;
};
const glossTaught = id => id && id !== lab?.id
  ? (KNOWN_LABS.has(id) ? `Taught in <a href="#${esc(id)}">${esc(KNOWN_LABS.get(id))}</a>` : `Taught in ${esc(id)} (coming soon)`)
  : id ? "Taught in this lab" : "";
const showGloss = el => {
  const e = glossEntry(el.dataset.term); if (!e) return;
  clearTimeout(glossHide);
  const g = glossPick(e), term = esc(el.dataset.term);
  // a term with more than one meaning says which subject's this is: [Networking], [Telephony]
  const all = GLOSSARY[el.dataset.term], areaId = e !== all ? lab?.area : (AREAS[0] || {}).id;
  const tag = all.senses ? ` <span class="gl-area">${esc((AREAS.find(a => a.id === areaId) || {}).title || areaId || "")}</span>` : "";
  if (!g) {   // several meanings and the lab doesn't pick one: each in a line
    glossTip.innerHTML = `<div class="gl-head"><b>${term}</b> · ${e.meanings.length} meanings${tag}</div>
      ${e.meanings.map(m => `<p class="gl-mean"><b>${esc(m.expansion || "")}</b>: ${esc(m.short || m.explain || "")}
        ${m.lab ? `<span class="gl-lab">${glossTaught(m.lab)}</span>` : ""}</p>`).join("")}`;
  } else {
    const taught = glossTaught(g.lab);
    glossTip.innerHTML = `<div class="gl-head"><b>${term}</b> · ${esc(g.expansion || "")}${tag}</div>
      <p>${esc(g.explain || "")}</p>${g.example ? `<p class="gl-ex">For example: ${esc(g.example)}</p>` : ""}
      ${(g.see || []).length ? `<div class="gl-see">See also: ${g.see.map(esc).join(", ")}</div>` : ""}
      ${(g.others || []).length ? `<div class="gl-see">${term} also means: ${g.others.map(m => esc(m.expansion || "")).join(", ")}</div>` : ""}
      ${taught ? `<div class="gl-lab">${taught}</div>` : ""}`;
  }
  glossTip.hidden = false;
  const r = el.getBoundingClientRect(), w = glossTip.offsetWidth, h = glossTip.offsetHeight;
  const left = Math.max(8, Math.min(r.left, innerWidth - w - 8));
  const top = r.bottom + h + 8 < innerHeight ? r.bottom + 6 : Math.max(8, r.top - h - 6);
  glossTip.style.left = `${left}px`; glossTip.style.top = `${top}px`;
};
const hideGloss = () => { glossHide = setTimeout(() => glossTip.hidden = true, 200); };
for (const [ev, fn] of [["mouseover", showGloss], ["focusin", showGloss], ["mouseout", hideGloss], ["focusout", hideGloss]])
  document.addEventListener(ev, e => { const a = e.target.closest?.("abbr.gl"); if (a) fn(a); });
glossTip.addEventListener("mouseenter", () => clearTimeout(glossHide));
glossTip.addEventListener("mouseleave", hideGloss);
glossTip.addEventListener("click", e => { if (e.target.closest("a")) glossTip.hidden = true; });
document.addEventListener("keydown", e => { if (e.key === "Escape") glossTip.hidden = true; });

// Every lab with a test node (role: tester) opens with the same safety line (WORKBOOK_ICD.md §8.10)
const safetyLine = () => lab.nodes && lab.nodes.some(n => n.role === "tester")
  ? `<p class="safety"><b>⚠ For this lab only.</b> The defense tests here run inside your lab and nowhere else. Sending their traffic on a network you don't own, or aren't allowed to test, is illegal.</p>` : "";
// Image sets this install leaves out (install.sh --areas, Gitea #1487): the lab is listed greyed, its workbook can be
// read, and it doesn't start; the note says which images it needs and the command that adds them.
const notInstalled = l => !!(l && l.not_installed && l.not_installed.length);
const niChip = l => notInstalled(l) ? `<span class="nichip" title="Needs the ${esc(l.not_installed.join(", "))} images, which this install leaves out">not installed</span>` : "";
function installNote() {
  if (!notInstalled(lab) || !lab.install_cmd) return "";
  const what = (lab.install_sets || []).map(x => `<b>${esc(x.id)}</b>${x.title ? ` (${esc(x.title)}${x.size ? `, about ${x.size} GB` : ""})` : ""}`).join(", ");
  return `<p class="ninote" role="note">ⓘ This lab needs the ${what} images, which this install leaves out, so it can't start. You can still read it. To add them, run on the computer PYITE is installed from:<code>${esc(lab.install_cmd)}</code><button class="copy" data-t="${esc(lab.install_cmd)}">Copy</button></p>`;
}
// The note above a workbook opened in place of the version a link named (Gitea #349)
function versionNote() {
  if (!lab || !lab.via) return "";
  const frr = labMode() === "frr", other = frr ? "SR Linux" : "FRR";
  const link = NF_PREFS.labModeLock ? "" : ` <a class="vother" href="#${esc(lab.via)}">Open the ${other} version ▶</a>`;
  return `<p class="vnote" role="note"><button class="vx" aria-label="Hide this note" data-tip>✕</button>Opened the ${frr ? "FRR" : "SR Linux"} version of this lab, because <b>Aa ▸ Lab versions</b> is set to ${frr ? "FRR only" : "Mixed"}.${link}</p>`;
}
components.workbook = (params, el) => {
  SHOW_SPECS.length = 0; DIAGRAMS.length = 0;
  const nid = nextLabId(), nt = nid && (KNOWN_LABS.get(nid) || nid);
  el.innerHTML = `<div class="panel md">${installNote()}${versionNote()}${safetyLine()}${marked.parse(lab.readme)}${nid ? `<div class="wbnext"><span class="muted">Next in this series: <b>${esc(nt)}</b></span>${nextLabBtn()}</div>` : ""}${lab.type === "reading" ? '<div class="wbnext readfoot"></div>' : ""}</div>`;
  const wn = $(".wbnext .nextlab", el); if (wn) wn.onclick = nextLab;
  const nc = $(".ninote .copy", el);
  if (nc) nc.onclick = () => navigator.clipboard.writeText(nc.dataset.t).then(() => { nc.textContent = "Copied"; setTimeout(() => { nc.textContent = "Copy"; }, 1500); }, () => {});
  // what the learner will be able to do (lab.yaml objectives, ICD §4.1), under the title (user, Dec 27)
  const objBox = () => {
    // not in troubleshooting labs: an objective can name the fault (depth-check-1, Dec 27), like play steps would
    const o = lab.troubleshooting ? [] : lab.objectives || [], md = $(".panel.md", el); if (!md || !o.length) return;
    const box = document.createElement("div"); box.className = "objectives"; box.setAttribute("role", "note");
    box.innerHTML = `<div class="oh">In this ${lab.type === "reading" ? "lesson" : "lab"} you will</div><ul>`
      + o.map(t => `<li>${marked.parseInline(String(t))}</li>`).join("") + "</ul>";
    const h1 = $("h1", md); if (h1) h1.after(box); else md.prepend(box);
  };
  objBox();
  const prereqBox = () => {   // what this lesson builds on (#1478), at the top of its "Before you start"
    const reqs = prereqList(lab), md = $(".panel.md", el); if (!md) return;
    let box = $(".prereqs", md);
    if (!reqs.length) { if (box) box.remove(); return; }
    if (!box) { box = document.createElement("div"); box.className = "prereqs"; box.setAttribute("role", "note");
      const h = $$("h2", md).find(x => /^Before you start\b/i.test(x.textContent.trim())), h1 = $("h1", md);
      const ob = $(".objectives", md);
      if (h) h.after(box); else if (ob) ob.after(box); else if (h1) h1.after(box); else md.prepend(box); }
    const own = $$("h2", md).some(x => /^Before you start\b/i.test(x.textContent.trim()));
    box.innerHTML = (own ? "" : '<div class="ph">Before you start</div>') + reqs.map(t => { const p = prereqInfo(t);
      const mark = !PROFILE ? '<span class="pm muted">·</span>' : p.met ? '<span class="pm ok" aria-label="met">✓</span>' : '<span class="pm todo" aria-label="not yet">○</span>';
      const name = p.href ? `<a href="${esc(p.href)}">${p.icon}${esc(p.label)}</a>` : `<button class="link pmod" data-m="${esc(p.mod)}">${esc(p.label)}</button>`;
      return `<div class="pr${p.met ? " met" : ""}">${mark}${name}${PROFILE ? `<span class="muted"> (${esc(p.why)})</span>` : ""}</div>`; }).join("")
      + '<div class="pnote muted">A guide, not a gate: start whenever you like.</div>';
    $$(".pmod", box).forEach(b => b.onclick = () => showModuleInNav(b.dataset.m));
  };
  prereqBox(); progressHooks.add(prereqBox);
  const vn = $(".vnote", el);
  if (vn) { const via = lab.via;
    $(".vx", vn).onclick = () => { vn.remove(); lab.via = null; };
    const vo = $(".vother", vn); if (vo) vo.onclick = () => AS_LINKED.add(via); }
  const readFoot = () => {   // a reading lesson is done when the learner says they've read it
    const f = $(".readfoot", el); if (!f || !lab || lab.type !== "reading") return;
    const i = LABS.findIndex(l => l.id === lab.id), nx = i >= 0 ? LABS[i + 1] : null;
    const next = nx ? `<a class="btn primary" href="#${nx.id}">Next: ${esc(nx.title)} ▶</a>` : "";
    if (!PROFILE) { f.innerHTML = `<span class="muted">Choose who's learning (👤, top right) to keep track of what you've read.</span><span class="spacer"></span>${next}`; return; }
    const done = labRec(lab.id).done;
    f.innerHTML = done ? `<b class="ok">✓ Read</b><button class="undo">Not read yet</button><span class="spacer"></span>${next}`
      : `<button class="primary mark">Mark as read</button><span class="spacer"></span>${next}`;
    const m = $(".mark", f), u = $(".undo", f);
    if (m) m.onclick = () => setLabDone(true);
    if (u) u.onclick = () => setLabDone(false);
  };
  readFoot(); progressHooks.add(readFoot);
  if (typeof lessonVideos === "function") lessonVideos(el);   // videos.js: a Watch button per Part
  renderDiagrams(el);
  glossaryReady.then(() => glossarize(el));
  const redraw = () => renderDiagrams(el); prefsHooks.add(redraw);
  $$(".show", el).forEach(card => card.querySelectorAll("button[data-mode]").forEach(b => b.onclick = () => {
    const spec = SHOW_SPECS[+card.dataset.show];
    if (b.dataset.mode === "stop") return stopShow();
    if (b.dataset.mode === "live") return showLive(card, spec);
    showSim(card, spec);
  }));
  const ids = lab.nodes.map(n => n.id);
  const nodeRe = new RegExp(`\\b(${ids.map(x => x.replace(/[-.]/g, "\\$&")).join("|")})\\b`, "g");
  $$(".codeblock", el).forEach(cb => {
    if (cb.dataset.nopaste || !lab.nodes.length) return;   // a reading lesson has no nodes to paste into (#331)
    let guess = cb.dataset.pin;
    for (let p = cb.previousElementSibling, k = 0; !guess && p && k < 3; p = p.previousElementSibling, k++) {
      const m = (p.textContent || "").match(nodeRe); if (m) guess = m[m.length - 1];
    }
    cb.dataset.node = guess || (lab.nodes.find(n => n.kind !== "host") || lab.nodes[0]).id;
    // ```bash / ```sh blocks on a router go to its Linux shell; everything else to the node CLI
    const target = () => {
      const node = cb.dataset.node, kind = (lab.nodes.find(n => n.id === node) || {}).kind;
      return {node, mode: ["bash", "sh"].includes(cb.dataset.lang) && kind !== "host" ? "shell" : "cli"};
    };
    // the block names its node: show it; the node is only a guess: let the learner pick
    const head = document.createElement("div"); head.className = "node";
    const shellNote = () => target().mode === "shell" ? " · Linux shell" : "";
    if (cb.dataset.pin) head.innerHTML = `on <b>${esc(cb.dataset.node)}</b>${shellNote()}`;
    else {
      head.innerHTML = `on <select title="Which node this runs on">${ids.map(i => `<option ${i === cb.dataset.node ? "selected" : ""}>${esc(i)}</option>`).join("")}</select><span></span>`;
      const sel = $("select", head), note = $("span", head);
      note.textContent = shellNote();
      sel.onchange = () => { cb.dataset.node = sel.value; note.textContent = shellNote(); };
    }
    const bar = document.createElement("div"); bar.className = "run";
    bar.innerHTML = `<button title="Paste into the node's terminal (you press Enter)">⇥ paste</button>`;
    cb.classList.add("hasnode"); cb.append(head, bar);
    $("button", bar).onclick = async () => {
      if (!lab.running) return alert("Start the lab first.");
      const {node, mode} = target();
      openTerm(node, mode);
      const key = `${node}:${mode}`;
      for (let i = 0; i < 50 && !terms[key]; i++) await new Promise(r => setTimeout(r, 50));
      if (terms[key]) terms[key].paste($("code", cb).textContent.replace(/\n$/, ""));
    };
  });
  vendorTabs(el);
  const webState = wireWeb(el); webHooks.add(webState);
  pairOutputs(el);
  STAGEDRAW.mountAll(el, SHOW_SPECS, lab.id);   // stage cards draw at rest (stage.js)
  SCENEDRAW.mountAll(el, SHOW_SPECS, lab.id);   // and scene cards (scene.js)
  engineCardsMount(el, SHOW_SPECS, lab.type === "reading" ? lab.id : null);   // engine cards (engine-card.js)
  if (typeof searchJump === "function") searchJump(el);   // search.js: a search hit named a Part of this workbook
  return {dispose: () => { stopShow(); prefsHooks.delete(redraw); progressHooks.delete(readFoot); progressHooks.delete(prereqBox); webHooks.delete(webState); }};
};

// Tabs over a command block: this lab's platform first (runnable), then other vendors (not run here)
const VENDOR_NAMES = {"ios-xe": "IOS-XE", ios: "IOS", "ios-xr": "IOS-XR", junos: "Junos", sros: "SR OS", eos: "EOS"};
const KIND_NAMES = {srl: "SR Linux", frr: "FRR", host: "Linux"};
function vendorTabs(el) {
  $$(".vendors", el).forEach(vd => {
    const cb = vd.previousElementSibling, spec = VENDORS[+vd.dataset.vendors] || {};
    if (!cb || !cb.classList.contains("codeblock")) { vd.hidden = true; return; }
    const pinKind = (lab.nodes.find(n => n.id === (cb.dataset.pin || cb.dataset.node)) || {}).kind;
    const wrap = document.createElement("div"); wrap.className = "vwrap";
    const tabs = [{name: KIND_NAMES[pinKind] || "This lab", body: cb}];
    for (const [k, v] of Object.entries(spec)) {
      const cmd = typeof v === "string" ? v : (v && v.cmd) || "", doc = v && typeof v === "object" ? String(v.doc || "") : "";
      if (!cmd) continue;
      const body = document.createElement("div"); body.className = "vbody"; body.hidden = true;
      body.innerHTML = `<pre><code>${esc(String(cmd).replace(/\n$/, ""))}</code></pre><div class="vnote">ⓘ not run in this lab` +
        (/^https:\/\//.test(doc) ? ` · <a href="${esc(doc)}" target="_blank" rel="noopener noreferrer">${esc(VENDOR_NAMES[k] || k)} docs ↗</a>` : "") + `</div>`;
      tabs.push({name: VENDOR_NAMES[k] || k, body});
    }
    const strip = document.createElement("div"); strip.className = "vtabs";
    strip.innerHTML = tabs.map((t, i) => `<button class="${i ? "" : "on"}" title="${i ? "Not run in this lab" : "Runs in this lab"}">${esc(t.name)}${i ? "" : " ▶"}</button>`).join("");
    cb.before(wrap); wrap.append(strip, cb, ...tabs.slice(1).map(t => t.body)); vd.hidden = true;
    $$("button", strip).forEach((b, i) => b.onclick = () => {
      $$("button", strip).forEach((x, j) => x.classList.toggle("on", i === j));
      tabs.forEach((t, j) => t.body.hidden = i !== j);
    });
  });
}

// An output block (```text, ```console, …) right after a command block reads as one pair with it:
// tucked under the command and tagged "output", with the usual space around the pair
const OUTPUT_LANGS = new Set(["", "text", "console", "plain", "output"]);
function pairOutputs(el) {
  $$(".codeblock", el).forEach(cb => {
    if (!cb.dataset.nopaste || !OUTPUT_LANGS.has(cb.dataset.lang)) return;
    let prev = cb.previousElementSibling;
    while (prev && prev.hidden) prev = prev.previousElementSibling;
    const cmd = prev && (prev.classList.contains("vwrap") || (prev.classList.contains("codeblock") && !prev.dataset.nopaste));
    if (!cmd) return;
    prev.classList.add("hasout"); cb.classList.add("out");
  });
}

let show = null;
function stopShow() {
  if (!show) return;
  show.timers.forEach(t => { clearTimeout(t); clearInterval(t); });
  if (show.ctl) show.ctl.abort();
  if (show.sim) simStop(show.sim);
  show.card.classList.remove("active");
  const s = show.card.querySelector('[data-mode="stop"]'); if (s) s.disabled = true;
  show.card.querySelectorAll('[data-mode="live"],[data-mode="sim"]').forEach(b => b.disabled = false);
  show.card.querySelector(".status").textContent = "";
  if (cy) { cy.remove(".pkt"); cy.elements().removeClass("path"); }
  show = null;
}
function beginShow(card, status) {
  stopShow();
  if (!card.matches(".stagecard, .scenecard") && !panel("topology")) openPanel("topology", "topology", "Topology", {}, "workbook");   // a stage card draws on itself
  show = {card, timers: [], ctl: null};
  card.classList.add("active");
  card.querySelector('[data-mode="stop"]').disabled = false;
  card.querySelectorAll('[data-mode="live"],[data-mode="sim"]').forEach(b => b.disabled = true);
  card.querySelector(".status").textContent = status;
}
let pktSeq = 0;
function sendPacket(path, label, color, speed = 700, tag = "") {   // tag: the packet's key fields, under the dot (pdu.js)
  if (!cy || path.length < 2 || path.some(n => cy.getElementById(n).empty())) return;
  const id = "pkt" + (pktSeq++);
  cy.add({group: "nodes", classes: "pkt", data: {id, label, color: color || css("--flow")}, position: {...cy.getElementById(path[0]).position()}});
  const dot = cy.getElementById(id);
  if (tag) pduAttachTag(dot, tag);
  for (let i = 1; i < path.length; i++) {
    const e = cy.edges(".link").filter(x => [x.source().id(), x.target().id()].sort().join() === [path[i - 1], path[i]].sort().join())[0];
    if (e) e.addClass("path");
  }
  let hop = 1;
  const step = () => {
    if (!cy || hop >= path.length || dot.removed()) {
      setTimeout(() => { if (!cy) return; cy.remove(dot); if (!cy.nodes(".pkt").nonempty()) cy.edges(".link").removeClass("path"); }, 250);
      return;
    }
    const to = {...cy.getElementById(path[hop]).position()};
    dot.scratch("_hop", {a: {...dot.position()}, b: to});   // placeMoving plans the label for this hop
    dot.animate({position: to}, {duration: speed * ANIM.k, easing: "ease-in-out-sine", complete: () => { hop++; step(); }});
  };
  step();
  return id;
}
function showSim(card, spec, opts) {
  if (SIMSTEPS.isSteps(spec)) return simStart(card, spec, opts);   // captioned steps (sim.js)
  beginShow(card, "simulated — not real packets");
  for (const st of spec.simulate || []) {
    const path = st.path || [st.from, st.to];
    const fire = () => sendPacket(path, st.label || "", st.color, st.speed || 700, PDU.tagText(PDU.norm(st)));
    let n = 0;
    show.timers.push(setTimeout(() => {
      fire(); n++;
      if (st.every) { const t = setInterval(() => { if (st.count && ++n >= st.count) clearInterval(t); fire(); }, st.every * 1000 * ANIM.k); show.timers.push(t); }
    }, (st.at || 0) * 1000 * ANIM.k));
  }
}
async function showLive(card, spec) {
  if (!lab.running) return alert("Start the lab to watch real packets, or use Simulate.");
  const lv = spec.live, [node, iface] = lv.link.split(":");
  const link = lab.links.find(l => (l.a === node && l.a_if === iface) || (l.b === node && l.b_if === iface));
  // a radio (sensor:mon0, ADR-0018): the air is no drawn link, so the card shows the packets, not moving dots
  const radio = !link && nodeRadios(node).includes(iface);
  if (!link && !radio) return alert(`No link ${lv.link} in this lab.`);
  beginShow(card, "watching real packets… (waiting for the next one)");
  if (!addrMap) addrMap = await api(`/labs/${lab.id}/addrs`).catch(() => ({}));
  const ctl = show.ctl = new AbortController();
  const peer = radio ? null : node === link.a ? link.b : link.a;
  const match = lv.match ? new RegExp(lv.match, "i") : null;
  let seen = 0, buf = "", named = "";   // named: the frame on the link that shows its label and tag
  // One labelled frame on the link at a time (#338): at BFD's or a flood's rate the next frame starts
  // before the last has arrived, and their labels and tags would pile up on each other and on the chips.
  // A frame that starts while another is still crossing goes as a bare dot; the table and status keep
  // every frame.
  const bare = () => { const d = named && cy && cy.getElementById(named); return !!(d && d.nonempty() && !d.removed()); };
  // The last decoded packet's fields, as a table under the controls (user, Dec 6). Hovering holds it,
  // so it can be read while packets keep coming; leaving shows the newest again.
  let box = card.querySelector(".pdulive"), latest = null;
  if (!box) { box = document.createElement("div"); box.className = "pdulive"; card.querySelector(".row").after(box); }
  box.innerHTML = ""; box.title = "The last matching packet. Hover to hold it.";
  const drawLatest = () => { if (latest && !box.matches(":hover")) box.innerHTML = pduTableHtml(latest.n, latest.note); };
  box.onmouseleave = drawLatest;
  try {
    const r = await fetch(`/api/labs/${lab.id}/capture?node=${encodeURIComponent(node)}&iface=${encodeURIComponent(iface)}&filter=${encodeURIComponent(lv.filter || "")}&detail=pdu`, {signal: ctl.signal});
    const rd = r.body.getReader(), dec = new TextDecoder();
    for (;;) {
      const {value, done} = await rd.read(); if (done) break;
      buf += dec.decode(value, {stream: true});
      const lines = buf.split("\n"); buf = lines.pop();
      for (const ln of lines) {
        // detail=pdu: one JSON line per packet with its key fields (pdu.py); a summary line from an older server
        const o = PDU.parseLive(ln), m = o ? null : ln.match(PKT_RE); if (!o && !m) continue;
        const [src, dst, proto, info] = o ? [o.src || "", o.dst || "", o.proto || "", o.info || ""] : [m[3], m[4], m[5], m[7]];
        if (match && !match.test(info + " " + proto)) continue;
        const [from, to] = radio ? [src || node, dst || "air"]
          : PDU.ends({src, dst, egress: o ? o.egress : undefined}, node, peer, addrMap);   // along the captured link (#337)
        const fields = o ? PDU.live(o.pdu) : null;
        const tag = (info.match(/\b(OPEN|UPDATE|KEEPALIVE|NOTIFICATION)\b/) || [fields ? fields.proto : proto])[0];
        if (radio) { /* no link to draw on */ }
        else if (bare()) sendPacket([from, to], "", lv.color, 900);
        else named = sendPacket([from, to], lv.label || tag, lv.color, 900, PDU.tagText(fields)) || "";
        if (fields) { latest = {n: fields, note: `${from} → ${to} · ${new Date().toLocaleTimeString()}`}; drawLatest(); }
        seen++;
        if (show && show.card === card) card.querySelector(".status").textContent = `live — ${seen} matching packet${seen > 1 ? "s" : ""}, last: ${from} → ${to} ${tag} at ${new Date().toLocaleTimeString()}`;
      }
    }
  } catch (e) { if (e.name !== "AbortError") card.querySelector(".status").textContent = e.message; }
}

// =====================================================================================
// Help: the learner's user guide in its own window (help.html, help.js), like the stage card's "Open large"
// =====================================================================================
// One Help window: opening it again brings the open one forward instead of opening (or reloading) another.
let helpWin = null;
function openHelp() {
  if (!helpWin || helpWin.closed) {
    helpWin = window.open("", "pyite-help", "popup,width=1180,height=860");
    if (!helpWin) return alert("Could not open the Help window: allow pop-ups for this page.");
    try { if (helpWin.location.href === "about:blank") helpWin.location.href = "/help.html"; } catch { helpWin.location.href = "/help.html"; }
  }
  helpWin.focus();
}
$("#btnHelp").onclick = openHelp;
$("#btnSearch").onclick = () => searchDialog();

// =====================================================================================
// boot
// =====================================================================================
createDv();
NF_PREFS.onChange(() => {
  dv.updateOptions({theme: dark() ? DV.themeDark : DV.themeLight});
  if (cy) { cy.style(graphStyle()); cy.resize(); placeAll(); }
  prefsHooks.forEach(fn => fn());
});
$("#btnDisplay").onclick = e => { const r = e.target.getBoundingClientRect(); NF_PREFS.menu(r.left, r.bottom + 4); };
addEventListener("hashchange", () => location.hash.length > 1 ? openLab(location.hash.slice(1)) : showHome());
initProfile().then(loadNav).then(() => {
  if (location.hash.length > 1) openLab(location.hash.slice(1));
  else showHome();
});
overlayTick();
