// PYITE lab builder: draw a topology (canvas) or write it (lab.yaml); both edit the same model.
// Panels: canvas, props, yaml, ipam, configs, checks. Saving writes a normal lab directory via /api/builder/save.
"use strict";
const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];
const css = v => getComputedStyle(document.documentElement).getPropertyValue(v).trim();
const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
const S = () => NF_PREFS.scale;
const store = {
  get: (k, d) => { try { return localStorage.getItem(k) ?? d; } catch { return d; } },
  set: (k, v) => { try { localStorage.setItem(k, v); } catch {} },
  del: k => { try { localStorage.removeItem(k); } catch {} },
};
async function api(path, opts = {}) {
  const r = await fetch("/api" + path, {headers: {"Content-Type": "application/json"}, ...opts});
  const j = await r.json();
  if (!r.ok) throw new Error(j.error || r.statusText);
  return j;
}
const post = (p, body) => api(p, {method: "POST", body: JSON.stringify(body || {})});

const KINDS = {srl: {label: "SR Linux", prefix: "r", ifname: n => `e1-${n}`},
               frr: {label: "FRR", prefix: "r", ifname: n => `eth${n}`},
               host: {label: "Host", prefix: "h", ifname: n => `eth${n}`}};
const KIND_COLOR = k => css(k === "srl" ? "--srl" : k === "host" ? "--host" : "--frr");
const LINK_RE = /^\s*([\w.-]+):([\w./-]+)\s+(?:--\s+)?([\w.-]+):([\w./-]+)\s*$/;

// ---------------------------------------------------------------- the model
let model = {id: "", title: "", summary: "", level: "intermediate", module: "90-my-labs",
             topology: {nodes: {}, links: []}};
let starter = "addressed", existing = null, selection = null;   // selection: {node} | {link: index} | null
let canvas = null, tool = null, linkFrom = null, preview = null;
const views = new Set();   // panel refresh callbacks, run on every model change

function parseLink(raw) {
  const m = String(raw).match(LINK_RE);
  return m ? {a: m[1], a_if: m[2], b: m[3], b_if: m[4]} : null;
}
const fmtLink = l => `${l.a}:${l.a_if} -- ${l.b}:${l.b_if}`;
const links = () => (model.topology.links || []).map(parseLink).filter(Boolean);
const nodes = () => model.topology.nodes || {};

// changed(source): something edited the model; every view except the source re-renders from it
let changeTimer = null;
function changed(source) {
  views.forEach(v => v(source));
  clearTimeout(changeTimer);
  changeTimer = setTimeout(refreshPreview, 350);
  store.set("nf-builder-draft", JSON.stringify({model, starter}));
}

function nextName(kind) {
  const p = KINDS[kind].prefix;
  for (let i = 1; ; i++) if (!nodes()[p + i]) return p + i;
}
function nextIf(node) {
  const kind = nodes()[node].kind;
  const used = new Set(links().flatMap(l => [l.a === node && l.a_if, l.b === node && l.b_if]).filter(Boolean));
  for (let i = 1; ; i++) if (!used.has(KINDS[kind].ifname(i))) return KINDS[kind].ifname(i);
}
function addNode(kind, pos) {
  const name = nextName(kind);
  model.topology.nodes[name] = {kind, pos: [Math.round(pos.x), Math.round(pos.y)]};
  selection = {node: name};
  changed();
  return name;
}
function addLink(a, b) {
  if (a === b) return;
  model.topology.links = [...(model.topology.links || []), fmtLink({a, a_if: nextIf(a), b, b_if: nextIf(b)})];
  selection = {link: model.topology.links.length - 1};
  changed();
}
function renameNode(from, to) {
  if (!to || to === from || nodes()[to] || !/^[a-zA-Z][\w-]{0,30}$/.test(to)) return false;
  const n = {};
  for (const [k, v] of Object.entries(nodes())) n[k === from ? to : k] = v;
  model.topology.nodes = n;
  model.topology.links = links().map(l => fmtLink({...l, a: l.a === from ? to : l.a, b: l.b === from ? to : l.b}));
  selection = {node: to};
  return true;
}
function deleteSelection() {
  if (!selection) return;
  if (selection.node) {
    const id = selection.node;
    delete model.topology.nodes[id];
    model.topology.links = links().filter(l => l.a !== id && l.b !== id).map(fmtLink);
  } else if (selection.link != null) {
    model.topology.links = (model.topology.links || []).filter((_, i) => i !== selection.link);
  }
  selection = null;
  changed();
}

async function refreshPreview() {
  if (!Object.keys(nodes()).length) { preview = {files: {}, ipam: [], checks: []}; views.forEach(v => v("preview")); return; }
  try {
    preview = await post("/builder/preview", {data: model, starter});
    // the plan's allocations become the model's ipam section, keeping descriptions the author edited
    const notes = Object.fromEntries((model.ipam || []).filter(e => e.note).map(e => [e.prefix, e.description]));
    model.ipam = preview.ipam.map(e => notes[e.prefix] ? {...e, description: notes[e.prefix], note: true} : e);
    if (!model.ipam.length) delete model.ipam;
  } catch (e) { preview = {error: e.message, files: {}, ipam: [], checks: []}; }
  views.forEach(v => v("preview"));
}

// =====================================================================================
// Dockview
// =====================================================================================
const DV = window["dockview-core"];
const components = {};
let dv = null;
function createDv() {
  const el = $("#dv");
  dv = DV.createDockview(el, {
    theme: NF_PREFS.isDark() ? DV.themeDark : DV.themeLight,
    createComponent: ({name}) => {
      const element = document.createElement("div");
      element.style.height = "100%";
      let inst = null;
      return {
        element,
        init: p => { inst = components[name](element, p.api) || null; },
        layout: () => inst && inst.resize && inst.resize(),
        dispose: () => inst && inst.dispose && inst.dispose(),
      };
    },
    getTabContextMenuItems: () => ["float", "popout", "maximize", "close"],
    createRightHeaderActionComponent: () => {
      const element = document.createElement("div");
      element.className = "dv-actions";
      element.innerHTML = `<button aria-label="Float over the layout" data-tip>▭</button><button aria-label="Open in a new window (second monitor)" data-tip>⧉</button>`;
      return {element, dispose() {}, init: ({group}) => {
        const [fl, po] = element.querySelectorAll("button");
        fl.onclick = () => group.activePanel && dv.addFloatingGroup(group.activePanel, {width: 520, height: 380});
        po.onclick = () => dv.addPopoutGroup(group, {popoutUrl: "/popout.html"}).catch(e => alert("Could not open a window: " + e.message));
      }};
    },
    popoutUrl: "/popout.html",
  });
  // dockview does not watch its container: re-layout whenever the window or header changes size
  const relayout = () => dv.layout(el.clientWidth, el.clientHeight, true);
  new ResizeObserver(relayout).observe(el);
  addEventListener("resize", relayout);
  dv.onDidLayoutChange(() => !restoring && store.set("nf-builder-layout", JSON.stringify(dv.toJSON())));
}
let restoring = false;
function defaultLayout() {
  restoring = true;
  dv.clear();
  dv.addPanel({id: "canvas", component: "canvas", title: "Canvas"});
  dv.addPanel({id: "yaml", component: "yaml", title: "lab.yaml", position: {referencePanel: "canvas", direction: "right"}});
  dv.addPanel({id: "props", component: "props", title: "Properties", position: {referencePanel: "yaml", direction: "above"}});
  dv.addPanel({id: "ipam", component: "ipam", title: "IPAM", position: {referencePanel: "canvas", direction: "below"}});
  dv.addPanel({id: "configs", component: "configs", title: "Generated configs", position: {referencePanel: "ipam", direction: "within"}});
  dv.addPanel({id: "checks", component: "checks", title: "Checks", position: {referencePanel: "ipam", direction: "within"}});
  try {
    dv.getPanel("yaml").group.api.setSize({width: Math.round(innerWidth * 0.34)});
    dv.getPanel("props").group.api.setSize({height: Math.round((innerHeight - 48) * 0.36)});
    dv.getPanel("canvas").group.api.setSize({height: Math.round((innerHeight - 48) * 0.64)});
  } catch {}
  dv.getPanel("ipam").api.setActive();
  restoring = false;
  store.set("nf-builder-layout", JSON.stringify(dv.toJSON()));
}
function restoreLayout() {
  const saved = store.get("nf-builder-layout");
  if (saved) {
    restoring = true;
    try {
      const l = JSON.parse(saved);
      // a pop-out window cannot reopen without a click: bring its panels back docked
      delete l.popoutGroups;
      dv.fromJSON(l);
    } catch { dv.clear(); }
    restoring = false;
    if (["canvas", "yaml", "props", "ipam", "configs", "checks"].every(id => dv.getPanel(id))) return;
  }
  defaultLayout();
}

// =====================================================================================
// Canvas
// =====================================================================================
// The canvas is the map's SVG renderer (topo-svg.js) behind a small canvas interface, BuilderCanvas.svg(box, on):
//   on: {bgTap(pos), bgDbl(pos), nodeTap(id), linkTap(index), dragEnd(id, pos)}   pos in the map's coordinates
//   kind                        "svg"
//   show(nodes, links, sel)     draw these: nodes [{id, kind, label, pos: [x, y]}], links [{id, idx, a, b, a_if,
//                               b_if}]; sel the selected node's or link's id (or null). Clears from() and highlight()
//   fit(padding, max)           fit the view to the nodes (zoom at most max, when given)
//   worldPos(clientX, clientY)  a point on the page, in the map's coordinates
//   arrange()                   lay the nodes out again and fit; returns {id: {x, y}}
//   from(id)                    mark the node a new link starts at (null: none)
//   highlight(nodeIds, linkIds) mark these (an IPAM row's hosts and their link)
//   count(), resize(), restyle(), destroy(), ready()
//   nodes(), links(), label(id), pos(id), clientPos(id), view(), click(id)   what is drawn (window.pyite.topo)
window.BuilderCanvas = window.BuilderCanvas || {};
window.BuilderCanvas.svg = (box, on, {scale, css: cssOf}) => {
  const R = PyiteTopo.svg.create(box, {nodes: [], links: [], scale, css: cssOf, fit: false, portOffset: 30, select: false});
  R.on("canvasClick", p => on.bgTap(p)).on("canvasDblClick", p => on.bgDbl(p))
    .on("nodeClick", id => on.nodeTap(id)).on("linkClick", id => on.linkTap(+id.slice(1)))
    .on("dragEnd", (id, p) => on.dragEnd(id, p));
  let fromId = null, hl = {nodes: [], links: []}, drawn = false;
  R.ready().then(() => { drawn = true; });
  // the marks a page puts on nodes and links: the link's start (dashed), an IPAM row's hosts (green), which wins
  const mark = () => {
    for (const id of R.nodes()) R.node(id).style({outline: hl.nodes.includes(id) ? {color: cssOf("--ok"), width: 3}
      : id === fromId ? {color: cssOf("--flow"), width: 3, dash: "6 3"} : null});
    for (const id of R.links()) R.link(id).style({color: hl.links.includes(id) ? cssOf("--ok") : null});
  };
  return {
    kind: "svg", R,
    show(nodes, links, sel) {
      fromId = null; hl = {nodes: [], links: []};
      R.data({nodes: nodes.map(n => ({...n})), links: links.map(l => ({id: l.id, a: l.a, b: l.b, a_if: l.a_if, b_if: l.b_if}))});
      mark(); R.select(sel);
    },
    // the first fit waits for the first frame too, when the panels have their sizes (dockview sets them after)
    fit(padding, max) { R.fit({padding, max: max || 3}); if (!drawn) R.ready().then(() => R.fit({padding, max: max || 3})); },
    worldPos: (x, y) => R.worldPos(x, y),
    arrange() { const p = R.arrange(); R.fit({padding: 60}); return p; },
    from(id) { fromId = id || null; mark(); },
    highlight(nodeIds, linkIds) { hl = {nodes: nodeIds, links: linkIds}; mark(); },
    count: () => R.nodes().length,
    resize() { R.resize(); },
    restyle() { R.restyle(); },
    destroy() { R.destroy(); },
    ready: () => R.ready(),
    nodes: () => R.nodes(), links: () => R.links(), label: id => R.label(id), pos: id => R.pos(id),
    clientPos: id => R.clientPos(id), view: () => R.view(), click: id => R.click(id),
  };
};

components.canvas = (el, api) => {
  el.innerHTML = `<div class="panel flush"><div class="topo">
      <div class="cy"></div>
      <div class="float palette">
        ${Object.entries(KINDS).map(([k, v]) => `<button class="tool" draggable="true" data-kind="${k}" title="Click, then click the canvas to place (stays on until Esc) · or drag onto the canvas"><i class="${k}" style="background:${KIND_COLOR(k)}"></i>${v.label}</button>`).join("")}
        <span class="sep"></span>
        <button class="tool" data-tool="link" title="Click two nodes to connect them (L)">⟷ Link</button>
        <button data-act="delete" title="Delete the selection (Delete)">Delete</button>
        <button data-act="layout" title="Arrange the nodes automatically">Arrange</button>
        <button data-act="fit" title="Fit the topology in view">Fit</button>
      </div>
      <div class="float cvhint"></div>
    </div></div>`;
  const box = $(".cy", el), hint = $(".cvhint", el);
  const setTool = t => {
    tool = tool === t ? null : t; linkFrom = null;
    canvas && canvas.from(null);
    $$(".palette button.tool", el).forEach(b => b.classList.toggle("on", (b.dataset.kind || b.dataset.tool) === tool));
    box.style.cursor = tool ? "crosshair" : "";
    setHint();
  };
  const setHint = () => {
    hint.textContent = tool === "link" ? (linkFrom ? `Link from ${linkFrom}: click the other end` : "Link: click the first node")
      : tool ? `Click the canvas to place ${KINDS[tool].label} nodes · Esc when done`
      : Object.keys(nodes()).length ? "Drag nodes to move · double-click empty space to add a node of the last kind · Delete removes"
      : "Start by placing nodes from the palette, or write lab.yaml on the right";
  };
  $$(".palette button.tool", el).forEach(b => b.onclick = () => setTool(b.dataset.kind || b.dataset.tool));
  $$(".palette button[data-kind]", el).forEach(b => b.ondragstart = e => e.dataTransfer.setData("text/nf-kind", b.dataset.kind));
  box.ondragover = e => e.preventDefault();
  box.ondrop = e => {
    e.preventDefault();
    const k = e.dataTransfer.getData("text/nf-kind"); if (!KINDS[k] || !canvas) return;
    lastKind = k;
    addNode(k, canvas.worldPos(e.clientX, e.clientY));
  };
  $('[data-act="delete"]', el).onclick = deleteSelection;
  $('[data-act="fit"]', el).onclick = () => canvas && canvas.fit(60);
  $('[data-act="layout"]', el).onclick = () => {
    if (!canvas || !canvas.count()) return;
    for (const [id, p] of Object.entries(canvas.arrange())) if (nodes()[id]) nodes()[id].pos = [Math.round(p.x), Math.round(p.y)];
    changed("canvas");
  };
  let lastKind = "frr";

  let first = true;
  const draw = source => {
    if (!canvas || source === "canvas" || source === "preview") return;
    const want = Object.entries(nodes()), ls = links();
    // positions written by hand in YAML may be missing: a grid, kept in the model
    want.forEach(([, n], i) => { if (!n.pos) n.pos = [120 + (i % 5) * 140, 100 + Math.floor(i / 5) * 120]; });
    canvas.show(want.map(([id, n]) => ({id, kind: n.kind || "frr", label: n.label || "", pos: n.pos})),
      ls.map((l, i) => ({...l, id: "l" + i, idx: i})).filter(l => nodes()[l.a] && nodes()[l.b]),
      selection && selection.node ? selection.node : selection && selection.link != null ? "l" + selection.link : null);
    // fit once when a saved lab opens; while editing, the view stays put so clicks land where expected
    if (first) { if (want.length > 1) canvas.fit(60, 1.3); first = false; }
    setHint();
  };
  const init = () => {
    canvas = BuilderCanvas.svg(box, {
      bgTap: pos => {
        if (tool && KINDS[tool]) { lastKind = tool; addNode(tool, pos); return; }
        selection = null; changed("select");
      },
      bgDbl: pos => { if (!tool) addNode(lastKind, pos); },
      nodeTap: id => {
        if (tool === "link") {
          if (!linkFrom) { linkFrom = id; canvas.from(id); setHint(); return; }
          const a = linkFrom; linkFrom = null; canvas.from(null);
          addLink(a, id); setHint(); return;
        }
        selection = {node: id}; changed("select");
      },
      linkTap: idx => { selection = {link: idx}; changed("select"); },
      dragEnd: (id, p) => {
        const n = nodes()[id];
        if (n) { n.pos = [Math.round(p.x), Math.round(p.y)]; changed("canvas"); }
      },
    }, {scale: S, css});
    views.add(draw);
    draw();
    const c = canvas;
    c.ready().then(() => { if (c === canvas) canvasDrawn(); });
  };
  // the canvas needs a sized container: create it the first time the panel has one
  const keys = e => {
    if (e.target.closest("input, textarea, select")) return;
    if ((e.key === "Delete" || e.key === "Backspace") && selection) { e.preventDefault(); deleteSelection(); }
    if (e.key === "l" || e.key === "L") setTool("link");
    if (e.key === "Escape") { tool && setTool(tool); selection = null; changed("select"); }
  };
  addEventListener("keydown", keys);
  // the canvas listens on the window it was created in: rebuild it when the panel moves to a pop-out window
  let drawnIn = null, ro = null;
  const watch = () => {
    if (ro) ro.disconnect();
    const W = box.ownerDocument.defaultView || window;
    ro = new W.ResizeObserver(sized);
    ro.observe(box);
    if (W !== window) W.addEventListener("keydown", keys);   // Delete / L / Esc inside the pop-out too
  };
  const sized = () => {
    if (!box.clientWidth || !box.clientHeight) return;
    if (canvas && drawnIn !== box.ownerDocument) { views.delete(draw); canvas.destroy(); canvas = null; watch(); }
    if (!canvas) { drawnIn = box.ownerDocument; first = true; init(); } else canvas.resize();
  };
  watch();
  const moved = api && api.onDidLocationChange ? api.onDidLocationChange(() => setTimeout(sized, 50)) : null;
  return {
    resize: sized,
    dispose: () => { if (moved) moved.dispose(); views.delete(draw); removeEventListener("keydown", keys); ro.disconnect(); if (canvas) canvas.destroy(); canvas = null; },
  };
};
function highlight(hosts) {
  if (!canvas) return;
  const ifs = new Set((hosts || []).map(h => h.node + ":" + h.iface));
  const ls = links().map((l, i) => ({...l, id: "l" + i})).filter(l => nodes()[l.a] && nodes()[l.b]);
  canvas.highlight((hosts || []).map(h => h.node), ls.filter(l => ifs.has(l.a + ":" + l.a_if) && ifs.has(l.b + ":" + l.b_if)).map(l => l.id));
}

// The canvas's test surface (scripts/ui-tests), the same for both renderers, like the workspace's map (app.js):
// ready() resolves once the canvas is drawn, with {renderer, nodes}. The SVG canvas's elements carry data-node
// and data-link too.
const CANVAS_WAIT = [];
function canvasDrawn() { for (const ok of CANVAS_WAIT.splice(0)) ok({renderer: canvas.kind, nodes: canvas.count()}); }
window.pyite = window.pyite || {};
window.pyite.topo = {
  get renderer() { return canvas ? canvas.kind : "svg"; },
  ready: () => new Promise(ok => {
    if (canvas && canvas.ready) canvas.ready().then(() => ok({renderer: canvas.kind, nodes: canvas.count()})); else CANVAS_WAIT.push(ok);
  }),
  nodes: () => canvas ? canvas.nodes() : [],
  links: () => canvas ? canvas.links() : [],
  label: id => canvas ? canvas.label(id) : null,
  pos: id => canvas ? canvas.pos(id) : null,             // a node's place on the canvas (map units)
  clientPos: id => canvas ? canvas.clientPos(id) : null, // a node's centre or a link's middle, on the page
  view: () => canvas ? canvas.view() : null,             // the canvas's zoom and pan: {k, x, y}
  click: id => { if (canvas) canvas.click(id); },        // what a click on this node or link does
  selected: () => selection ? {...selection} : null,     // the builder's selection: {node} | {link: index}
};

// =====================================================================================
// lab.yaml (code view)
// =====================================================================================
const ORDER = ["id", "title", "module", "order", "level", "duration", "tags", "summary", "objectives", "builder", "topology", "ipam", "checks", "tests"];
function toYaml() {
  const keys = [...ORDER.filter(k => k in model), ...Object.keys(model).filter(k => !ORDER.includes(k))]
    .filter(k => model[k] !== undefined && model[k] !== "");
  // one key at a time so ipam assignments can stay one line each
  return keys.map(k => jsyaml.dump({[k]: model[k]}, {lineWidth: 120, noRefs: true, flowLevel: k === "ipam" ? 3 : -1})).join("")
    .replace(/^(\s+pos:)\n\s+- (-?\d+)\n\s+- (-?\d+)/gm, "$1 [$2, $3]");
}
components.yaml = el => {
  el.innerHTML = `<div class="panel flush"><div class="yaml"><textarea spellcheck="false"></textarea><div class="bar">Edit here or on the canvas — both stay in sync.</div></div></div>`;
  const ta = $("textarea", el), bar = $(".bar", el);
  let typing = null, editing = false;
  ta.onfocus = () => editing = true;
  ta.onblur = () => { editing = false; render(); };
  ta.oninput = () => {
    clearTimeout(typing);
    typing = setTimeout(() => {
      try {
        const d = jsyaml.load(ta.value) || {};
        if (typeof d !== "object" || Array.isArray(d)) throw new Error("lab.yaml must be a mapping");
        d.topology = d.topology || {}; d.topology.nodes = d.topology.nodes || {}; d.topology.links = d.topology.links || [];
        for (const [n, s] of Object.entries(d.topology.nodes)) {
          d.topology.nodes[n] = s || {};
          if (!d.topology.nodes[n].kind) d.topology.nodes[n].kind = "frr";
          if (!KINDS[d.topology.nodes[n].kind]) throw new Error(`node ${n}: kind must be one of ${Object.keys(KINDS).join(", ")}`);
        }
        const bad = d.topology.links.find(l => !parseLink(l));
        if (bad) throw new Error(`bad link "${bad}" — expected r1:e1-1 -- r2:e1-1`);
        model = d; syncHeader(); selection = null;
        bar.className = "bar"; bar.textContent = "✓ parsed — canvas updated";
        changed("yaml");
      } catch (e) { bar.className = "bar err"; bar.textContent = "✗ " + (e.reason || e.message) + (e.mark ? ` (line ${e.mark.line + 1})` : ""); }
    }, 400);
  };
  const render = source => {
    if (source === "yaml" || editing) return;
    const v = toYaml();
    if (ta.value !== v) { const top = ta.scrollTop; ta.value = v; ta.scrollTop = top; }
  };
  views.add(render); render();
  return {dispose: () => views.delete(render)};
};

// =====================================================================================
// Properties
// =====================================================================================
components.props = el => {
  el.innerHTML = `<div class="panel props"></div>`;
  const box = $(".props", el);
  const render = source => {
    if (source === "props" || source === "canvas") return;
    if (selection && selection.node && nodes()[selection.node]) {
      const id = selection.node, n = nodes()[id];
      const ifs = links().map((l, i) => ({l, i})).filter(({l}) => l.a === id || l.b === id);
      box.innerHTML = `<h3>Node ${esc(id)}</h3>
        <div class="two"><div><label>Name</label><input class="nm" value="${esc(id)}"></div>
        <div><label>Kind</label><select class="kd">${Object.entries(KINDS).map(([k, v]) => `<option value="${k}" ${k === n.kind ? "selected" : ""}>${v.label}</option>`).join("")}</select></div></div>
        <label>Label (shown under the icon)</label><input class="lb" value="${esc(n.label || "")}" placeholder="e.g. AS65001 or spine">
        <label>Interfaces</label>
        ${ifs.length ? `<table class="hops">${ifs.map(({l, i}) => { const mine = l.a === id ? l.a_if : l.b_if, peer = l.a === id ? `${l.b}:${l.b_if}` : `${l.a}:${l.a_if}`;
          return `<tr><td><code>${esc(mine)}</code></td><td class="muted">→ ${esc(peer)}</td><td>${ipOf(id, mine)}</td></tr>`; }).join("")}</table>` : '<div class="muted">No links yet — use ⟷ Link on the canvas.</div>'}
        <div class="row"><button class="del">Delete node</button></div>`;
      $(".nm", box).onchange = e => { if (renameNode(id, e.target.value.trim())) changed(); else e.target.value = id; };
      $(".kd", box).onchange = e => {
        const old = n.kind; n.kind = e.target.value;
        // interface names follow the platform: e1-N on SR Linux, ethN elsewhere
        model.topology.links = links().map(l => {
          const fix = (node, i) => node !== id ? i : KINDS[n.kind].ifname(+(i.match(/(\d+)$/) || [0, 1])[1]);
          return fmtLink({...l, a_if: fix(l.a, l.a_if), b_if: fix(l.b, l.b_if)});
        });
        if (old !== n.kind) changed();
      };
      $(".lb", box).oninput = e => { if (e.target.value) n.label = e.target.value; else delete n.label; changed("props"); };
      $(".del", box).onclick = deleteSelection;
    } else if (selection && selection.link != null && links()[selection.link]) {
      const i = selection.link, l = links()[i];
      box.innerHTML = `<h3>Link ${esc(l.a)} ⟷ ${esc(l.b)}</h3>
        <div class="two"><div><label>${esc(l.a)} interface</label><input class="ai" value="${esc(l.a_if)}"></div>
        <div><label>${esc(l.b)} interface</label><input class="bi" value="${esc(l.b_if)}"></div></div>
        <label>Addressing (from the starter)</label><div>${ipOf(l.a, l.a_if)} ⟷ ${ipOf(l.b, l.b_if)}</div>
        <div class="row"><button class="del">Delete link</button></div>`;
      const upd = () => {
        const a_if = $(".ai", box).value.trim(), b_if = $(".bi", box).value.trim();
        if (!/^[\w./-]+$/.test(a_if) || !/^[\w./-]+$/.test(b_if)) return;
        model.topology.links[i] = fmtLink({...l, a_if, b_if}); changed("props");
      };
      $(".ai", box).onchange = upd; $(".bi", box).onchange = upd;
      $(".del", box).onclick = deleteSelection;
    } else {
      box.innerHTML = `<h3>Lab</h3>
        <label>Summary (one or two sentences, shown in the lab list)</label><textarea class="sm">${esc(model.summary || "")}</textarea>
        <div class="two"><div><label>Level</label><select class="lv">${["foundation", "intermediate", "advanced", "expert"].map(v => `<option ${v === model.level ? "selected" : ""}>${v}</option>`).join("")}</select></div>
        <div><label>Module (group in the lab list)</label><input class="md" value="${esc(model.module || "")}"></div></div>
        <p class="muted">Select a node or link to edit it. Nodes: ${Object.keys(nodes()).length} · links: ${links().length}</p>`;
      $(".sm", box).oninput = e => { model.summary = e.target.value; changed("props"); };
      $(".lv", box).onchange = e => { model.level = e.target.value; changed("props"); };
      $(".md", box).onchange = e => { model.module = e.target.value.trim() || "90-my-labs"; changed("props"); };
    }
  };
  views.add(render); render();
  return {dispose: () => views.delete(render)};
};
function ipOf(node, iface) {
  const e = (model.ipam || []).flatMap(e => e.hosts.map(h => ({...h, plen: e.prefix.split("/")[1]}))).find(h => h.node === node && h.iface === iface);
  return e ? `<code>${esc(e.ip)}/${esc(e.plen)}</code>` : '<span class="muted">unaddressed</span>';
}

// =====================================================================================
// IPAM, generated configs, checks
// =====================================================================================
components.ipam = el => {
  el.innerHTML = `<div class="panel"><div class="tbl"></div></div>`;
  const render = source => {
    if (source === "ipam") return;
    const rows = model.ipam || [];
    $(".tbl", el).innerHTML = !rows.length
      ? `<div class="empty">${starter === "blank" ? "The Blank starter allocates nothing; learners address the lab themselves." : "Add routers and links to allocate addresses."}</div>`
      : `<div class="muted" style="margin-bottom:6px">Allocated by the <b>${esc(starter)}</b> starter. Click a row to see it on the canvas; edit a description to keep your own note.</div>
         <table class="hops ipam"><tr><th>Prefix</th><th>Use</th><th>Description</th><th>Assigned</th></tr>${rows.map((e, i) =>
        `<tr data-i="${i}"><td><code>${esc(e.prefix)}</code></td><td><span class="use ${esc(e.use)}">${esc(e.use)}</span></td>
         <td><input value="${esc(e.description)}" data-i="${i}"></td>
         <td>${e.hosts.map(h => `<div><code>${esc(h.ip)}</code> <span class="muted">${esc(h.node)} ${esc(h.iface)}</span></div>`).join("")}</td></tr>`).join("")}</table>`;
    $$("tr[data-i]", el).forEach(tr => tr.onclick = () => {
      $$("tr.sel", el).forEach(x => x.classList.remove("sel")); tr.classList.add("sel");
      highlight(rows[+tr.dataset.i].hosts);
    });
    $$("input[data-i]", el).forEach(inp => inp.oninput = () => {
      const e = model.ipam[+inp.dataset.i];
      e.description = inp.value; e.note = true;
      views.forEach(v => v !== render && v("ipam"));
      store.set("nf-builder-draft", JSON.stringify({model, starter}));
    });
  };
  views.add(render); render();
  return {dispose: () => views.delete(render)};
};

components.configs = el => {
  el.innerHTML = `<div class="panel"><div class="files"></div><pre class="out muted">—</pre></div>`;
  let cur = null;
  const render = () => {
    const files = (preview && preview.files) || {};
    const names = Object.keys(files).sort();
    if (!names.includes(cur)) cur = names[0];
    $(".files", el).innerHTML = names.map(n => `<button class="${n === cur ? "on" : ""}" data-f="${esc(n)}">${esc(n.replace("configs/", ""))}</button>`).join("");
    $$(".files button", el).forEach(b => b.onclick = () => { cur = b.dataset.f; render(); });
    $(".out", el).textContent = preview && preview.error ? preview.error : cur ? files[cur] : "Add nodes to see the configs the starter generates.";
    $(".out", el).classList.toggle("muted", !cur);
  };
  views.add(render); render();
  return {dispose: () => views.delete(render)};
};

components.checks = el => {
  el.innerHTML = `<div class="panel"></div>`;
  const render = () => {
    const cs = (preview && preview.checks) || [];
    const keep = existing && !$("#regen").checked;
    el.firstChild.innerHTML = keep
      ? `<p class="muted">Keeping the lab's existing checks (regenerate is off).</p>` + (model.checks || []).map(c => `<div class="check">${esc(c.name)}</div>`).join("")
      : cs.length ? `<p class="muted">Saving adds these checks, so learners get a pass/fail Checks panel:</p>` + cs.map(c => `<div class="check">${esc(c.name)} <span class="muted">· on ${esc(c.node)}</span></div>`).join("")
      : `<div class="empty">No generated checks for this starter. Add your own under <code>checks:</code> in lab.yaml.</div>`;
  };
  views.add(render); render();
  return {dispose: () => views.delete(render)};
};

// =====================================================================================
// header: id, title, starter, save
// =====================================================================================
function syncHeader() {
  $("#labId").value = model.id || "";
  $("#labTitle").value = model.title || "";
}
$("#labId").oninput = e => {
  e.target.value = e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, "-");
  model.id = e.target.value; changed();
};
$("#labTitle").oninput = e => { model.title = e.target.value; changed(); };
$("#starter").onchange = e => { starter = e.target.value; changed(); };
$("#regen").onchange = () => changed();
$("#back").onclick = () => location.href = existing ? `index.html#${existing}` : "index.html";
$("#btnLayout").onclick = defaultLayout;
$("#btnDisplay").onclick = e => { const r = e.target.getBoundingClientRect(); NF_PREFS.menu(r.left, r.bottom + 4); };

async function save(andStart) {
  if (!model.id) { $("#labId").focus(); return alert("Give the lab an id first (lowercase letters, digits, dashes)."); }
  if (!model.title) model.title = model.id;
  const regenerate = !existing || $("#regen").checked;
  try {
    const r = await post("/builder/save", {data: model, starter, regenerate});
    existing = r.id; model.id = r.id; store.del("nf-builder-draft");
    history.replaceState(null, "", "#" + r.id);
    banner(`Saved to <code>${esc(r.path || "labs/" + r.id + "/")}</code> (${r.files.length} config file${r.files.length === 1 ? "" : "s"} written)` +
      (r.errors.length ? ` — <b>warnings:</b> ${esc(r.errors.join("; "))}` : "") + `. <a href="index.html#${esc(r.id)}">Open in the workspace →</a>`);
    $("#regenWrap").style.display = ""; $("#regen").checked = false;
    if (andStart) {
      await post(`/labs/${r.id}/start`);
      location.href = `index.html#${r.id}`;
    }
  } catch (e) { alert("Save failed: " + e.message); }
}
$("#btnSave").onclick = () => save(false);
$("#btnSaveStart").onclick = () => save(true);
function banner(html) { const b = $("#banner"); b.innerHTML = html; b.classList.toggle("on", !!html); }

// =====================================================================================
// boot
// =====================================================================================
async function boot() {
  const info = await api("/builder/kinds");
  for (const k of Object.keys(KINDS)) if (!info.kinds[k]) delete KINDS[k];   // e.g. SR Linux on an FRR-only install
  $("#starter").innerHTML = Object.entries(info.starters).map(([k, v]) => `<option value="${k}" title="${esc(v)}">${esc(v.split(" - ")[0])}</option>`).join("");
  $("#regenWrap").style.display = "none";
  const id = location.hash.slice(1);
  if (id) {
    try {
      const src = await api("/builder/source?id=" + encodeURIComponent(id));
      model = src.data;
      model.topology = model.topology || {nodes: {}, links: []};
      model.topology.links = (model.topology.links || []).map(l => typeof l === "string" ? l : l.endpoints ? l.endpoints.join(" -- ") : l);
      starter = (model.builder && model.builder.starter) || "blank";
      if (src.editable) {
        existing = model.id;
        $("#regenWrap").style.display = "";
        banner(`Editing <b>${esc(model.id)}</b>. Topology changes are saved; turn on <i>regenerate configs</i> to rewrite configs, checks and tests from the starter.`);
      } else {
        // a curriculum lab: work on a copy so its configs, checks and solution stay intact
        model.id = model.id + "-copy"; model.title = (model.title || model.id) + " (copy)";
        model.module = "90-my-labs"; delete model.checks; delete model.tests;
        banner(`Copy of a curriculum lab — saving creates <code>${esc(model.id)}</code> with fresh configs from the starter.`);
      }
    } catch (e) { banner(esc(e.message)); }
  } else {
    const draft = store.get("nf-builder-draft");
    if (draft) try { ({model, starter} = JSON.parse(draft)); banner("Restored your unsaved draft. <a href='#' id='clearDraft'>Start over</a>"); } catch {}
  }
  $("#starter").value = starter;
  syncHeader();
  createDv();
  restoreLayout();
  const cd = $("#clearDraft");
  if (cd) cd.onclick = e => { e.preventDefault(); store.del("nf-builder-draft"); location.reload(); };
  changed();
}
NF_PREFS.onChange(() => {
  dv && dv.updateOptions({theme: NF_PREFS.isDark() ? DV.themeDark : DV.themeLight});
  if (canvas) canvas.restyle();
});
// builder.html#<lab> opens that lab; switching the hash reloads into the other lab
addEventListener("hashchange", () => { if (location.hash.slice(1) !== (existing || "")) location.reload(); });
boot();
