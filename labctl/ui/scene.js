// =====================================================================================
// Scenes (WORKBOOK_ICD §6.1 "Scenes"): a `show` card with a `scene:` draws a picture that is not a
// network, and plays its captioned steps on it (sim.js), the same way a stage card does. Five types,
// picked per card by what the idea is (user, Dec 19):
//   lanes     rows x ordered columns: pipeline stages, an Ansible play across hosts, boot order
//   tree      layout graph: Git commits on branch rows; layout outline: files, processes
//   table     the card's own tables, drawn as the picture, with tones per cell and arrows between
//             rows that refer to each other (a NetBox interface -> its device)
//   ladder    parties left to right, messages down the page: an API call, SIP
//   terminal  a command, then its output, with the part that matters highlighted
// A scene may also be a pair of two different types (user, Dec 19), driven by the same steps.
// Every value a scene shows comes from a real run (user, Dec 19); `from:` says which.
// Every type uses the same step keys: mark (a chip or tone on an item), add / del (show or hide an
// item declared hidden), pins (move a named pointer: a branch, HEAD, the lanes' "now"), send (a
// message), run (a terminal's command), tables (as on every card). Nothing here knows Git or Ansible.
//
// SCENE (first half) is pure, no DOM, so it runs under node for the unit tests: it reads a scene and
// checks a card (the same rules as labctl validate, labctl/pyite/scene.py). SCENEDRAW (second half)
// lays each type out once per card, from every state the card can reach, so nothing moves between
// steps, and plugs into sim.js as a drawing surface.
// =====================================================================================
const SCENE = (() => {
  const SIM = typeof SIMSTEPS !== "undefined" ? SIMSTEPS : require("./sim.js");
  const TYPES = ["lanes", "tree", "table", "ladder", "terminal"];
  const TONES = ["ok", "info", "warn", "bad", "muted"];
  const LIMITS = {lanes: 8, slots: 8, items: 32, laneLabel: 16, slotLabel: 24, itemText: 24, chip: 24,
    treeNodes: 16, rows: 4, nodeLabel: 24, pin: 16, tables: 3, tableRows: 12, columns: 6, cell: 32,
    tableTitle: 60, parties: 6, partyLabel: 20, messages: 16, message: 40, drop: 24, host: 40, prompt: 24, runLines: 12,
    lineLen: 100, termLines: 60, steps: 12, from: 100, time: 16, late: 3};
  const ID_RE = /^[A-Za-z0-9_.@-]+$/;
  const STEP_KEYS = ["caption", "send", "mark", "add", "del", "pins", "run", "tables"];
  const FRAME_KEYS = ["from", "to", "label", "color", "at", "speed", "drop", "pdu", "new", "tag", "time", "late"];
  const obj = v => v && typeof v === "object" && !Array.isArray(v);
  const str = v => typeof v === "string" || typeof v === "number";
  const parts = spec => [].concat(spec && spec.scene != null ? spec.scene : []);
  // "id" or {id: label}: lanes' slots, ladders' parties
  const idLabel = v => typeof v === "string" ? {id: v, label: v} : obj(v) && Object.keys(v).length === 1
    ? {id: Object.keys(v)[0], label: String(Object.values(v)[0])} : null;
  const unknown = (where, v, keys) => { const b = Object.keys(v).filter(k => !keys.includes(k)); return b.length ? [`${where}: unknown key(s) ${b.join(", ")}`] : []; };

  // ------------------------------------------------------------- reading one scene
  // Never throws: {type, errors, items (ids a step may mark), hideable (ids add/del may name),
  // pins (pin names allowed, or null for any), pinTargets (ids a pin may point at), sends (party/item ids
  // a message may go between, or null when the type takes no messages), ...the type's own fields}.
  function parse(sc, spec) {
    const errors = [];
    if (!obj(sc)) return {type: null, errors: ["scene must be a mapping with a type"], items: new Set()};
    const type = sc.type;
    if (!TYPES.includes(type)) return {type: null, errors: [`scene type '${type}' is not one of ${TYPES.join(", ")}`], items: new Set()};
    const p = {type, errors, items: new Set(), hideable: new Set(), pins: [], pinTargets: new Set(), sends: null, run: false};
    // from: where the scene's output, values or history come from (a real run, ICD §6.1 "Scenes": MUST)
    if (sc.from != null && (typeof sc.from !== "string" || !sc.from.trim() || sc.from.length > LIMITS.from)) errors.push(`from: one line (at most ${LIMITS.from} characters) naming the real run`);
    const dup = (where, ids) => { const seen = new Set(); ids.forEach(id => { if (seen.has(id)) errors.push(`${where}: '${id}' is there twice`); seen.add(id); }); };
    if (type === "lanes") {
      errors.push(...unknown("scene (lanes)", sc, ["type", "lanes", "slots", "items", "from"]));
      const lanes = Array.isArray(sc.lanes) ? sc.lanes.map(idLabel) : null, slots = Array.isArray(sc.slots) ? sc.slots.map(idLabel) : null;
      if (!lanes || !lanes.length || lanes.some(x => !x)) errors.push("lanes: a list of lane names (or {name: label})");
      if (!slots || !slots.length || slots.some(x => !x)) errors.push("slots: a list of column names (or {name: label}), in order");
      p.lanes = (lanes || []).filter(Boolean); p.slots = (slots || []).filter(Boolean);
      if (p.lanes.length > LIMITS.lanes) errors.push(`${p.lanes.length} lanes (at most ${LIMITS.lanes})`);
      if (p.slots.length > LIMITS.slots) errors.push(`${p.slots.length} slots (at most ${LIMITS.slots})`);
      p.lanes.forEach(l => { if (!ID_RE.test(l.id)) errors.push(`lane '${l.id}': use letters, digits, '_', '.', '@' and '-'`); if (l.label.length > LIMITS.laneLabel) errors.push(`lane '${l.id}': label is over ${LIMITS.laneLabel} characters`); });
      p.slots.forEach(s => { if (!ID_RE.test(s.id)) errors.push(`slot '${s.id}': use letters, digits, '_', '.', '@' and '-'`); if (s.label.length > LIMITS.slotLabel) errors.push(`slot '${s.id}': label is over ${LIMITS.slotLabel} characters`); });
      dup("lanes", p.lanes.map(l => l.id)); dup("slots", p.slots.map(s => s.id));
      const laneIds = p.lanes.map(l => l.id), slotIds = p.slots.map(s => s.id);
      p.grid = sc.items == null;
      if (p.grid) p.items_ = p.lanes.flatMap(l => p.slots.map(s => ({id: `${l.id}.${s.id}`, lane: l.id, at: slotIds.indexOf(s.id), span: 1, text: "", hidden: false})));
      else if (!Array.isArray(sc.items)) { errors.push("items: a list of {id, lane, at, span, text}"); p.items_ = []; }
      else {
        p.items_ = [];
        const used = {};
        sc.items.forEach((it, i) => {
          const where = `item ${i + 1}`;
          if (!obj(it)) return errors.push(`${where}: a mapping {id, lane, at, span, text}`);
          errors.push(...unknown(where, it, ["id", "lane", "at", "span", "text", "hidden"]));
          const id = String(it.id ?? ""), at = slotIds.indexOf(String(it.at)), span = it.span == null ? 1 : it.span;
          if (!ID_RE.test(id)) errors.push(`${where}: needs an id (letters, digits, '_', '.', '@', '-')`);
          if (!laneIds.includes(String(it.lane))) errors.push(`${where}: lane '${it.lane}' is not one of the lanes`);
          if (at < 0) errors.push(`${where}: at '${it.at}' is not one of the slots`);
          if (!Number.isInteger(span) || span < 1 || at + span > slotIds.length) errors.push(`${where}: span ${span} doesn't fit the slots`);
          if (it.text != null && String(it.text).length > LIMITS.itemText) errors.push(`${where}: text is over ${LIMITS.itemText} characters`);
          if (at >= 0 && Number.isInteger(span)) for (let k = at; k < at + span; k++) {
            const c = `${it.lane}/${k}`;
            if (used[c]) errors.push(`${where}: overlaps ${used[c]} in lane ${it.lane}`); else used[c] = id;
          }
          p.items_.push({id, lane: String(it.lane), at, span, text: it.text == null ? "" : String(it.text), hidden: !!it.hidden});
        });
        if (p.items_.length > LIMITS.items) errors.push(`${p.items_.length} items (at most ${LIMITS.items})`);
        dup("items", p.items_.map(it => it.id));
      }
      p.items_.forEach(it => { p.items.add(it.id); if (it.hidden) p.hideable.add(it.id); });
      p.pins = ["now"]; slotIds.forEach(s => p.pinTargets.add(s));
      p.sends = new Set(p.items);
    } else if (type === "tree") {
      errors.push(...unknown("scene (tree)", sc, ["type", "layout", "rows", "nodes", "pins", "from"]));
      const layout = sc.layout == null ? "outline" : sc.layout;
      if (!["graph", "outline"].includes(layout)) errors.push(`layout '${layout}' is not graph or outline`);
      p.layout = layout;
      p.rows = layout === "graph" ? (Array.isArray(sc.rows) ? sc.rows.map(String) : []) : [];
      if (layout === "graph" && (!p.rows.length || p.rows.length > LIMITS.rows)) errors.push(`rows: 1-${LIMITS.rows} row names (one per branch), top first`);
      if (layout === "outline" && sc.rows != null) errors.push("rows: only a graph has rows");
      const nodes = Array.isArray(sc.nodes) ? sc.nodes : null;
      if (!nodes || !nodes.length) errors.push("nodes: a list of {id, label, ...}");
      p.nodes = [];
      const seen = new Set();
      (nodes || []).forEach((n, i) => {
        const where = `node ${i + 1}`;
        if (!obj(n)) return errors.push(`${where}: a mapping {id, label, ...}`);
        errors.push(...unknown(where, n, layout === "graph" ? ["id", "label", "row", "parents", "hidden"] : ["id", "label", "parent", "hidden"]));
        const id = n.id == null ? "" : String(n.id);
        if (!ID_RE.test(id)) errors.push(`${where}: needs an id (letters, digits, '_', '.', '@', '-')`);
        if (n.label != null && String(n.label).length > LIMITS.nodeLabel) errors.push(`node '${id}': label is over ${LIMITS.nodeLabel} characters`);
        const nn = {id, label: n.label == null ? "" : String(n.label), hidden: !!n.hidden, parents: [], row: null, parent: null};
        if (layout === "graph") {
          nn.row = n.row == null ? null : String(n.row);
          if (!p.rows.includes(nn.row)) errors.push(`node '${id}': row '${n.row}' is not one of the rows`);
          nn.parents = n.parents == null ? [] : Array.isArray(n.parents) ? n.parents.map(String) : [String(n.parents)];
          if (nn.parents.length > 2) errors.push(`node '${id}': at most two parents (a merge)`);
          nn.parents.forEach(q => seen.has(q) || errors.push(`node '${id}': parent '${q}' must come earlier in nodes`));
        } else if (n.parent != null) {
          nn.parent = String(n.parent);
          if (!seen.has(nn.parent)) errors.push(`node '${id}': parent '${nn.parent}' must come earlier in nodes`);
          else {   // the outline is drawn in this order, so each node follows its parent's subtree
            const prev = p.nodes[p.nodes.length - 1], anc = [];
            for (let a = prev; a; a = a.parent ? p.nodes.find(x => x.id === a.parent) : null) anc.push(a.id);
            if (!anc.includes(nn.parent)) errors.push(`node '${id}': list it right after its parent '${nn.parent}' or that parent's other children`);
          }
        }
        if (seen.has(id)) errors.push(`nodes: '${id}' is there twice`);
        seen.add(id); p.nodes.push(nn);
      });
      if (p.nodes.length > LIMITS.treeNodes) errors.push(`${p.nodes.length} nodes (at most ${LIMITS.treeNodes})`);
      p.nodes.forEach(n => { p.items.add(n.id); p.pinTargets.add(n.id); if (n.hidden) p.hideable.add(n.id); });
      p.pinTones = {};
      if (sc.pins != null) {
        if (layout !== "graph" || !obj(sc.pins)) errors.push("pins: {name: tone}, on a graph only");
        else for (const [k, v] of Object.entries(sc.pins)) { if (!TONES.includes(v)) errors.push(`pin '${k}': tone '${v}' is not one of ${TONES.join(", ")}`); p.pinTones[k] = v; }
      }
      p.pins = layout === "graph" ? null : [];
    } else if (type === "table") {
      errors.push(...unknown("scene (table)", sc, ["type", "refs", "from"]));
      const tables = obj(spec && spec.tables) ? spec.tables : {};
      p.tables = Object.keys(tables);
      if (!p.tables.length) errors.push("a table scene draws the card's tables: give tables:");
      if (p.tables.length > LIMITS.tables) errors.push(`${p.tables.length} tables (at most ${LIMITS.tables})`);
      // a title is drawn above its table, and the drawing grows to fit it (#1589): keep it to one short line
      p.tables.forEach(t => { if (t.length > LIMITS.tableTitle) errors.push(`table '${t}': title is over ${LIMITS.tableTitle} characters`); });
      p.tables.forEach(t => { p.items.add(t); const c = (tables[t] || {}).columns; if (Array.isArray(c) && c.length > LIMITS.columns) errors.push(`table '${t}': ${c.length} columns (at most ${LIMITS.columns})`); });
      p.refs = [];
      if (sc.refs != null) {
        if (!obj(sc.refs)) errors.push("refs: {<table>: {<column>: <table it points into>}}");
        else for (const [t, cols] of Object.entries(sc.refs)) {
          if (!p.tables.includes(t)) { errors.push(`refs: '${t}' is not one of the tables`); continue; }
          if (!obj(cols)) { errors.push(`refs '${t}': {<column>: <table>}`); continue; }
          const have = (tables[t] || {}).columns || [];
          for (const [col, target] of Object.entries(cols)) {
            if (!have.includes(col)) errors.push(`refs '${t}': '${col}' is not one of its columns`);
            else if (have.indexOf(col) === 0) errors.push(`refs '${t}': '${col}' is the row key; refer from another column`);
            if (!p.tables.includes(String(target))) errors.push(`refs '${t}'.${col}: '${target}' is not one of the tables`);
            p.refs.push({table: t, column: col, col: have.indexOf(col), target: String(target)});
          }
        }
      }
    } else if (type === "ladder") {
      errors.push(...unknown("scene (ladder)", sc, ["type", "parties", "from"]));
      const ps = Array.isArray(sc.parties) ? sc.parties.map(idLabel) : null;
      if (!ps || ps.some(x => !x)) errors.push("parties: a list of names (or {name: label}), left to right");
      p.parties = (ps || []).filter(Boolean);
      if (p.parties.length < 2 || p.parties.length > LIMITS.parties) errors.push(`${p.parties.length} parties (2-${LIMITS.parties})`);
      p.parties.forEach(q => { if (!ID_RE.test(q.id)) errors.push(`party '${q.id}': use letters, digits, '_', '.', '@' and '-'`); if (q.label.length > LIMITS.partyLabel) errors.push(`party '${q.id}': label is over ${LIMITS.partyLabel} characters`); });
      dup("parties", p.parties.map(q => q.id));
      p.parties.forEach(q => p.items.add(q.id));
      p.sends = new Set(p.items);
    } else if (type === "terminal") {
      errors.push(...unknown("scene (terminal)", sc, ["type", "id", "host", "prompt", "from"]));
      // two terminals side by side (user, Dec 19): each has an id, and a step's run: is {<id>: {cmd, out, hl}}
      p.key = parts(spec).filter(s => obj(s) && s.type === "terminal").length === 2 ? String(sc.id ?? "") : null;
      if (p.key != null && !ID_RE.test(p.key)) errors.push("a terminal in a pair of two terminals needs an id: (letters, digits, '_', '.', '@' and '-')");
      p.host = sc.host == null ? "" : String(sc.host); p.prompt = sc.prompt == null ? "$" : String(sc.prompt);
      if (p.host.length > LIMITS.host) errors.push(`host is over ${LIMITS.host} characters`);
      if (!p.prompt || p.prompt.length > LIMITS.prompt) errors.push(`prompt: 1-${LIMITS.prompt} characters`);
      p.run = true;
    }
    return p;
  }

  // ------------------------------------------------------------- checking a card
  // A chip ("text", a bare tone, or {text, tone}) on a mark.
  function chipErr(where, v) {
    if (v == null) return [];
    if (typeof v === "string") return v.length > LIMITS.chip ? [`${where}: '${v}' is over ${LIMITS.chip} characters`] : [];
    if (!obj(v)) return [`${where}: a mark is text, a tone, {text, tone} or null`];
    const out = unknown(where, v, ["text", "tone"]);
    if (v.tone != null && !TONES.includes(v.tone)) out.push(`${where}: tone '${v.tone}' is not one of ${TONES.join(", ")}`);
    if (v.text != null && String(v.text).length > LIMITS.chip) out.push(`${where}: '${v.text}' is over ${LIMITS.chip} characters`);
    return out;
  }
  // Errors in a card with a scene (labctl validate makes the same ones: labctl/pyite/scene.py).
  function cardErrors(spec) {
    const errs = [];
    if (!obj(spec)) return ["show block must be a mapping"];
    const list = parts(spec);
    if (Array.isArray(spec.scene)) {
      if (list.length !== 2) errs.push("a paired scene is a list of two scenes");
      else if (obj(list[0]) && obj(list[1]) && list[0].type === list[1].type && list[0].type !== "terminal") errs.push("a paired scene is two different types, or two terminals");
      else if (obj(list[0]) && obj(list[1]) && list[0].type === "terminal" && list[1].type === "terminal" && list[0].id != null && String(list[0].id) === String(list[1].id)) errs.push("the two terminals need different ids");
    }
    const ps = list.map(sc => parse(sc, spec));
    ps.forEach(p => errs.push(...p.errors));
    for (const k of ["stage", "engine", "live"]) if (spec[k] != null) errs.push(`a scene card has no ${k}: (ICD §6.1 "Scenes")`);
    if (typeof spec.simplifies !== "string" || !spec.simplifies.trim()) errs.push("a scene card says what it simplifies (simplifies: one sentence)");
    const sim = spec.simulate;
    if (!Array.isArray(sim) || !sim.length || !sim.every(s => obj(s) && typeof s.caption === "string" && s.caption.trim())) {
      errs.push("a scene card plays captioned steps (simulate: entries, each with a caption)");
      return errs;
    }
    if (sim.length < 2 || sim.length > LIMITS.steps) errs.push(`${sim.length} steps (2-${LIMITS.steps})`);
    if (errs.length) return errs;
    // what the steps may name, over the whole scene (or both halves of a pair)
    const items = new Set(), hide = new Set(), pinT = new Set(), sends = new Set();
    let pinNames = [], anyPin = false, run = false, takesSend = false;
    const allIds = [];
    for (const p of ps) {
      p.items.forEach(i => { items.add(i); allIds.push(i); }); p.hideable.forEach(i => hide.add(i)); p.pinTargets.forEach(i => pinT.add(i));
      if (p.pins === null) anyPin = true; else pinNames = pinNames.concat(p.pins);
      if (p.sends) { takesSend = true; p.sends.forEach(i => sends.add(i)); }
      if (p.run) run = true;
    }
    if (ps.length === 2) { const seen = new Set(); allIds.forEach(i => { if (seen.has(i)) errs.push(`'${i}' names an item in both scenes of the pair`); seen.add(i); }); }
    const table = ps.find(p => p.type === "table");
    const start = spec.start == null ? {} : spec.start;
    if (!obj(start)) errs.push("start: {mark, pins}");
    else errs.push(...unknown("start", start, ["mark", "pins"]));
    const markErr = (where, d) => {
      if (d == null) return;
      if (!obj(d)) return errs.push(`${where}: mark is {item: chip}`);
      for (const [id, v] of Object.entries(d)) {
        if (table && table.tables.includes(id)) {
          if (!obj(v)) { errs.push(`${where} '${id}': {<row key>: tone | {<column>: tone} | null}`); continue; }
          const cols = ((spec.tables || {})[id] || {}).columns || [];
          for (const [row, t] of Object.entries(v)) {
            if (t == null) continue;
            if (typeof t === "string") { if (!TONES.includes(t)) errs.push(`${where} '${id}' row '${row}': tone '${t}' is not one of ${TONES.join(", ")}`); }
            else if (obj(t)) for (const [c, tt] of Object.entries(t)) {
              if (!cols.includes(c)) errs.push(`${where} '${id}' row '${row}': '${c}' is not one of its columns`);
              if (tt != null && !TONES.includes(tt)) errs.push(`${where} '${id}' row '${row}': tone '${tt}' is not one of ${TONES.join(", ")}`);
            } else errs.push(`${where} '${id}' row '${row}': a tone or {column: tone}`);
          }
          continue;
        }
        if (!items.has(id)) { errs.push(`${where}: '${id}' is not an item in the scene`); continue; }
        errs.push(...chipErr(`${where} '${id}'`, v));
      }
    };
    // a pin belongs to the scene that names it (lanes: now) or else to a graph, which takes any name;
    // it must point at an item of that scene
    const pinScene = k => ps.find(p => Array.isArray(p.pins) && p.pins.includes(k)) || ps.find(p => p.pins === null);
    const pinErr = (where, d) => {
      if (d == null) return;
      if (!obj(d)) return errs.push(`${where}: pins is {name: item}`);
      for (const [k, v] of Object.entries(d)) {
        const p = pinScene(k);
        if (!p) { errs.push(`${where}: '${k}' is not a pin here${pinNames.length ? ` (${pinNames.join(", ")})` : ""}`); continue; }
        if (p.pins === null && k.length > LIMITS.pin) errs.push(`${where}: pin '${k}' is over ${LIMITS.pin} characters`);
        if (v != null && !p.pinTargets.has(String(v))) errs.push(`${where}: pin '${k}' points at '${v}', which is not in the ${p.type} scene`);
      }
    };
    if (obj(start)) { markErr("start mark", start.mark); pinErr("start pins", start.pins); }
    let messages = 0;
    const terms = ps.filter(p => p.type === "terminal"), terms2 = terms.length === 2, termKeys = terms2 ? terms.map(p => p.key) : [""];
    const tstate = Object.fromEntries(termKeys.map(k => [k, {lines: 0, runs: 0}]));
    const checkRun = (where, r, t) => {
      const w = where.includes(" run") ? where : `${where} run`;
      if (!obj(r)) return errs.push(`${w}: {cmd, out, hl}`);
      errs.push(...unknown(w, r, ["cmd", "out", "hl", "from"]));
      if (r.from != null && (typeof r.from !== "string" || !r.from.trim() || r.from.length > LIMITS.from)) errs.push(`${w} from: one line (at most ${LIMITS.from} characters) naming the real run`);
      const cmd = r.cmd == null ? "" : String(r.cmd), out = r.out == null ? "" : String(r.out).replace(/\n$/, "");
      // a run with only hl: moves the highlight on the output already shown, and prints nothing (#1363)
      const again = !cmd && !out && r.hl != null && t.runs > 0;
      if (!cmd && !out && !again) errs.push(`${w}: needs a cmd, an out, or both (or only hl: to move the highlight)`);
      if (!t.runs && !cmd) errs.push(`${w}: the first run needs a cmd`);
      const lines = out ? out.split("\n") : [];
      if (lines.length > LIMITS.runLines) errs.push(`${w}: ${lines.length} output lines (at most ${LIMITS.runLines}); trim it to what matters`);
      [cmd, ...lines].forEach(l => l.length > LIMITS.lineLen && errs.push(`${w}: a line is over ${LIMITS.lineLen} characters: '${l.slice(0, 30)}…'`));
      t.lines += lines.length + (cmd ? 1 : 0); t.runs++;
      const shown = again ? (t.last || "") : cmd + "\n" + out;
      if (!again) t.last = shown;
      if (r.hl != null) {
        if (!obj(r.hl)) errs.push(`${w} hl: {<text in the output>: tone}`);
        else for (const [tx, tone] of Object.entries(r.hl)) {
          if (!TONES.includes(tone)) errs.push(`${w} hl '${tx}': tone '${tone}' is not one of ${TONES.join(", ")}`);
          if (!shown.includes(tx)) errs.push(again ? `${w} hl: '${tx}' is not in the output above` : `${w} hl: '${tx}' is not in this step's command or output`);
        }
      }
    };
    sim.forEach((s, j) => {
      const where = `step ${j + 1}`;
      errs.push(...unknown(where, s, STEP_KEYS).map(e => e + " (scene steps take " + STEP_KEYS.slice(1).join(", ") + ")"));
      markErr(`${where} mark`, s.mark); pinErr(`${where} pins`, s.pins);
      for (const k of ["add", "del"]) if (s[k] != null) {
        if (!Array.isArray(s[k])) { errs.push(`${where} ${k}: a list of item ids`); continue; }
        s[k].forEach(id => hide.has(String(id)) || errs.push(`${where} ${k}: '${id}' is not an item declared hidden: true`));
      }
      if (s.send != null) {
        if (!takesSend) errs.push(`${where}: send: needs a ladder or lanes scene`);
        else if (!Array.isArray(s.send)) errs.push(`${where}: send is a list of messages`);
        else s.send.forEach((f, k) => {
          const w = `${where} message ${k + 1}`;
          if (!obj(f)) return errs.push(`${w}: a mapping {from, to, label}`);
          errs.push(...unknown(w, f, FRAME_KEYS));
          if (!sends.has(String(f.from)) || !sends.has(String(f.to))) errs.push(`${w}: from and to must be in the scene (${[f.from, f.to].filter(x => !sends.has(String(x))).join(", ")})`);
          else if (String(f.from) === String(f.to)) errs.push(`${w}: from and to are the same; mark the item instead`);
          else if (!ps.some(p => p.sends && p.sends.has(String(f.from)) && p.sends.has(String(f.to)))) errs.push(`${w}: from and to are in different scenes of the pair`);
          if (f.label != null && String(f.label).length > LIMITS.message) errs.push(`${w}: label is over ${LIMITS.message} characters`);
          if (f.drop != null && String(f.drop).length > LIMITS.drop) errs.push(`${w}: drop reason is over ${LIMITS.drop} characters`);
          if (f.time != null || f.late != null) {
            const lad = ps.find(p => p.type === "ladder" && p.sends.has(String(f.from)));
            if (!lad) errs.push(`${w}: time: and late: are for ladder messages`);
            if (f.time != null && (!str(f.time) || !String(f.time).trim() || String(f.time).length > LIMITS.time)) errs.push(`${w}: time: a label of 1-${LIMITS.time} characters, such as "+40 ms"`);
            if (f.late != null && !(Number.isInteger(f.late) && f.late >= 1 && f.late <= LIMITS.late)) errs.push(`${w}: late: 1-${LIMITS.late} (how many rows later the message lands)`);
            if (f.late != null && f.drop != null) errs.push(`${w}: a dropped message never lands; leave out late:`);
          }
          messages++;
        });
      }
      if (s.run != null) {
        if (!run) { errs.push(`${where}: run: needs a terminal scene`); return; }
        if (!terms2) return checkRun(where, s.run, tstate[""]);
        if (!obj(s.run)) return errs.push(`${where} run: {<terminal id>: {cmd, out, hl}} (this card has two terminals: ${termKeys.join(", ")})`);
        for (const [id, r] of Object.entries(s.run)) {
          if (!termKeys.includes(id)) errs.push(`${where} run: '${id}' is not one of the terminals (${termKeys.join(", ")})`);
          else checkRun(`${where} run ${id}`, r, tstate[id]);
        }
      }
    });
    if (ps.some(p => p.type === "ladder") && messages > LIMITS.messages) errs.push(`${messages} messages (at most ${LIMITS.messages}); split the exchange into two cards`);
    if (run) for (const k of termKeys) {
      const t = tstate[k], name = terms2 ? `terminal '${k}'` : "a terminal scene";
      if (!t.runs) errs.push(terms2 ? `${name} needs run: on at least one step` : "a terminal scene needs run: on at least one step");
      if (t.lines > LIMITS.termLines) errs.push(`${terms2 ? name + ": " : ""}${t.lines} terminal lines in all (at most ${LIMITS.termLines})`);
    }
    if (table) {   // every table's rows, at every step, stay within the limits
      for (let k = 0; k <= sim.length; k++) {
        const st = SIM.stateAt(spec, k).state;
        for (const [name, t] of Object.entries(st.tables)) {
          if (t.rows.length > LIMITS.tableRows) { errs.push(`table '${name}': ${t.rows.length} rows after step ${k} (at most ${LIMITS.tableRows})`); break; }
          for (const r of t.rows) for (const c of r) if (String(c ?? "").length > LIMITS.cell) errs.push(`table '${name}': '${c}' is over ${LIMITS.cell} characters`);
        }
      }
    }
    return [...new Set(errs)];
  }
  // Tables a table scene draws as its picture (sim.js leaves them out of the step area).
  const ownTables = spec => spec && spec.scene && parts(spec).some(s => obj(s) && s.type === "table") && obj(spec.tables) ? Object.keys(spec.tables) : [];
  // Every state the card can reach, start first: the layout is fitted to all of them, so nothing moves.
  const states = spec => Array.from({length: (spec.simulate || []).length + 1}, (_, k) => SIM.stateAt(spec, k).state);
  // Warnings, not errors (labctl validate prints them): a terminal that doesn't say which real run its output
  // comes from, on the scene or on every step's run (user, Dec 19: every scene shows a real run).
  function warnings(spec) {
    const terms = parts(spec).filter(s => obj(s) && s.type === "terminal");
    const steps = Array.isArray(spec.simulate) ? spec.simulate : [];
    for (const term of terms) {
      if (term.from) continue;
      const runs = steps.map(s => obj(s) && obj(s.run) ? (terms.length === 2 ? s.run[String(term.id)] : s.run) : null).filter(obj);
      if (!(runs.length && runs.every(r => r.from))) return ["a terminal scene with no from: (say which real run its output comes from)"];
    }
    return [];
  }
  return {TYPES, TONES, LIMITS, STEP_KEYS, parse, parts, cardErrors, warnings, ownTables, states};
})();
if (typeof module !== "undefined") module.exports = SCENE;

// ---------------------------------------------------------------- drawing (browser only)
const SCENEDRAW = typeof document === "undefined" ? null : (() => {
  const NS = "http://www.w3.org/2000/svg";
  const e = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
  const NOTE = "Simplified:";
  // Text widths as the page draws them (a canvas with the page's font), so boxes fit their text.
  const ctx = document.createElement("canvas").getContext("2d");
  const FONT = () => getComputedStyle(document.body).fontFamily || "sans-serif";
  const MONO = 'ui-monospace, SFMono-Regular, Menlo, Consolas, monospace';
  function W(text, px = 12, {bold = false, mono = false} = {}) {
    ctx.font = `${bold ? "700 " : ""}${px}px ${mono ? MONO : FONT()}`;
    return Math.ceil(ctx.measureText(String(text ?? "")).width);
  }
  const chip = (x, y, text, tone, cls = "") => {
    const w = W(text, 10, {bold: true}) + 14;
    return `<g class="sc-chip ${e(tone || "info")} ${cls}"><rect x="${x - w / 2}" y="${y - 8.5}" width="${w}" height="17" rx="8.5"/><text x="${x}" y="${y + 3.5}">${e(text)}</text></g>`;
  };
  const svgOpen = (w, h, cls) => `<svg class="scene ${cls}" xmlns="${NS}" viewBox="0 0 ${Math.ceil(w)} ${Math.ceil(h)}" style="--scene-w:${Math.ceil(w)}px">`;
  const toneOf = m => m && m.tone ? m.tone : "";

  // ------------------------------------------------------------- lanes
  function lanesLayout(p, spec) {
    const all = SCENE.states(spec);
    const laneW = Math.max(...p.lanes.map(l => W(l.label, 12, {bold: true}))) + 22;
    const wrap = label => {   // a slot label on one line, or two split at the space nearest the middle
      const one = W(label, 11);
      if (one <= 120 || !label.includes(" ")) return [label];
      const sp = [...label.matchAll(/ /g)].map(m => m.index), mid = label.length / 2;
      const at = sp.reduce((b, i) => Math.abs(i - mid) < Math.abs(b - mid) ? i : b, sp[0]);
      return [label.slice(0, at), label.slice(at + 1)];
    };
    const heads = p.slots.map(s => wrap(s.label));
    const cellText = it => [it.text, ...all.map(st => (st.mark[it.id] || {}).text || "")];
    let slotW = Math.max(88, ...heads.flat().map(t => W(t, 11) + 14));
    for (const it of p.items_) for (const t of cellText(it)) slotW = Math.max(slotW, (W(t, 11, {bold: true}) + 26) / it.span);
    const headH = heads.some(h => h.length > 1) ? 34 : 22, rowH = 44;
    return {laneW, slotW, headH, rowH, heads, w: laneW + p.slots.length * slotW + 6, h: headH + 8 + p.lanes.length * rowH + 4};
  }
  function lanesSvg(p, spec, st, changed) {
    const L = p._l || (p._l = lanesLayout(p, spec)), x0 = L.laneW, y0 = L.headH + 8;
    let s = svgOpen(L.w, L.h, "sc-lanes");
    L.heads.forEach((h, i) => h.forEach((line, j) => { s += `<text class="sc-slot" x="${x0 + i * L.slotW + L.slotW / 2}" y="${(h.length > 1 ? 12 : 16) + j * 13}">${e(line)}</text>`; }));
    const now = p.slots.findIndex(x => x.id === st.pins.now);
    if (now >= 0) s += `<rect class="sc-now${changed && changed.pins.includes("now") ? " flash" : ""}" x="${x0 + now * L.slotW + 2}" y="${y0 - 4}" width="${L.slotW - 4}" height="${p.lanes.length * L.rowH + 4}" rx="6"/>`;
    p.lanes.forEach((ln, j) => {
      const y = y0 + j * L.rowH;
      s += `<text class="sc-lane" x="8" y="${y + L.rowH / 2 + 4}">${e(ln.label)}</text>`;
      if (j < p.lanes.length - 1) s += `<line class="sc-grid" x1="${x0}" x2="${L.w - 4}" y1="${y + L.rowH}" y2="${y + L.rowH}"/>`;
    });
    for (const it of p.items_) {
      if (st.hidden.includes(it.id)) continue;
      const j = p.lanes.findIndex(l => l.id === it.lane), y = y0 + j * L.rowH, x = x0 + it.at * L.slotW, m = st.mark[it.id];
      const text = m && m.text ? m.text : it.text, fl = changed && (changed.mark.includes(it.id) || changed.add.includes(it.id)) ? " flash" : "";
      s += `<g class="sc-cell ${e(toneOf(m))}${fl}" data-item="${e(it.id)}"><title>${e(it.id)}${text ? ": " + e(text) : ""}</title><rect x="${x + 7}" y="${y + 8}" width="${it.span * L.slotW - 14}" height="${L.rowH - 16}" rx="6"/>`
        + (text ? `<text x="${x + it.span * L.slotW / 2}" y="${y + L.rowH / 2 + 4}">${e(text)}</text>` : "") + "</g>";
    }
    return s + `<g class="sc-fx"></g></svg>`;
  }
  const lanesCentre = (p, id) => {
    const L = p._l, it = p.items_.find(x => x.id === id); if (!it) return null;
    const j = p.lanes.findIndex(l => l.id === it.lane);
    return {x: L.laneW + (it.at + it.span / 2) * L.slotW, y: L.headH + 8 + j * L.rowH + L.rowH / 2};
  };

  // ------------------------------------------------------------- tree: graph (commits on branch rows)
  function graphLayout(p, spec) {
    const all = SCENE.states(spec);
    let stack = 1;
    const mine = id => p.nodes.some(n => n.id === id);   // in a pair, the other scene's pins aren't this graph's
    for (const st of all) { const c = {}; for (const id of Object.values(st.pins)) if (mine(id)) c[id] = (c[id] || 0) + 1; stack = Math.max(stack, ...Object.values(c), 0); }
    const pinNames = [...new Set(all.flatMap(st => Object.keys(st.pins).filter(k => mine(st.pins[k]))))];
    const colW = Math.max(92, ...p.nodes.flatMap(n => [W(n.id, 10.5, {bold: true, mono: true}), W(n.label, 10.5)].map(w => w + 18)),
      ...pinNames.map(n => W(n, 10, {bold: true}) + 30));
    const rowLabelW = Math.max(...p.rows.map(r => W(r, 11))) + 14;
    const top = 22 + stack * 19, rowH = 52 + top;   // a row: its pins above, the node, its id and label under it
    const cols = {}; p.nodes.forEach((n, i) => { cols[n.id] = i; });
    const X = id => rowLabelW + colW / 2 + cols[id] * colW, Y = id => top + p.rows.indexOf(p.nodes.find(n => n.id === id).row) * rowH;
    return {colW, rowLabelW, top, rowH, X, Y, pinNames, w: rowLabelW + p.nodes.length * colW + 4, h: top + (p.rows.length - 1) * rowH + 48};
  }
  // An edge from a parent to a child: along the parent's row, down or up in the middle of a gap between
  // columns (never under a label), then along the child's row. A first parent on another row turns just
  // after the parent (a branch starting); a second parent (a merge) turns just before the child.
  function graphEdge(L, p, from, to, second) {
    const x1 = L.X(from), y1 = L.Y(from), x2 = L.X(to), y2 = L.Y(to);
    if (y1 === y2) return `M${x1} ${y1} H${x2}`;
    const m = second ? x2 - L.colW / 2 : x1 + L.colW / 2, r = Math.min(10, Math.abs(y2 - y1) / 2), d = Math.sign(y2 - y1);
    return `M${x1} ${y1} H${m - r} Q${m} ${y1} ${m} ${y1 + d * r} V${y2 - d * r} Q${m} ${y2} ${m + r} ${y2} H${x2}`;
  }
  function graphSvg(p, spec, st, changed) {
    const L = p._l || (p._l = graphLayout(p, spec));
    let s = svgOpen(L.w, L.h, "sc-graph");
    p.rows.forEach((r, i) => { s += `<text class="sc-rowlbl" x="4" y="${L.top + i * L.rowH + 4}">${e(r)}</text>`; });
    const shown = p.nodes.filter(n => !st.hidden.includes(n.id));
    for (const n of shown) n.parents.forEach((q, i) => { if (!st.hidden.includes(q)) s += `<path class="sc-edge" d="${graphEdge(L, p, q, n.id, i > 0)}"/>`; });
    for (const n of shown) {
      const x = L.X(n.id), y = L.Y(n.id), m = st.mark[n.id], fl = changed && (changed.add.includes(n.id) || changed.mark.includes(n.id)) ? " flash" : "";
      s += `<g class="sc-commit ${e(toneOf(m))}${fl}" data-item="${e(n.id)}"><title>${e(n.id)}${n.label ? " · " + e(n.label) : ""}</title><circle cx="${x}" cy="${y}" r="11"/>`
        + `<text class="sc-sha" x="${x}" y="${y + 27}">${e(n.id)}</text>${n.label ? `<text class="sc-msg" x="${x}" y="${y + 40}">${e(n.label)}</text>` : ""}</g>`;
    }
    const at = {};
    for (const name of L.pinNames) {   // pins in one fixed order, stacked above their node
      const id = st.pins[name]; if (id == null || st.hidden.includes(id) || !p.nodes.some(n => n.id === id)) continue;
      const i = at[id] = (at[id] || 0) + 1;
      s += chip(L.X(id), L.Y(id) - 22 - (i - 1) * 19, name, p.pinTones[name] || "info", `sc-pin${changed && changed.pins.includes(name) ? " flash" : ""}`);
    }
    return s + "</svg>";
  }

  // ------------------------------------------------------------- tree: outline (files, processes)
  function outlineLayout(p, spec) {
    const all = SCENE.states(spec), depth = {};
    p.nodes.forEach(n => { depth[n.id] = n.parent ? depth[n.parent] + 1 : 0; });
    let w = 0;
    for (const n of p.nodes) {
      const tx = 12 + depth[n.id] * 22 + W(n.label || n.id, 12.5, {mono: true, bold: true});
      const chipW = Math.max(0, ...all.map(st => st.mark[n.id] && st.mark[n.id].text ? W(st.mark[n.id].text, 10, {bold: true}) + 14 : 0));
      w = Math.max(w, tx + (chipW ? 14 + chipW : 0));
    }
    return {depth, w: Math.max(w + 10, 240), h: p.nodes.length * 24 + 10};
  }
  function outlineSvg(p, spec, st, changed) {
    const L = p._l || (p._l = outlineLayout(p, spec)), shown = p.nodes.filter(n => !st.hidden.includes(n.id));
    let s = svgOpen(L.w, L.h, "sc-outline");
    shown.forEach((n, i) => {
      const d = L.depth[n.id], y = 18 + i * 24, x = 12 + d * 22, m = st.mark[n.id];
      if (n.parent) {
        const pi = shown.findIndex(q => q.id === n.parent);
        if (pi >= 0) s += `<path class="sc-tline" d="M${x - 16} ${18 + pi * 24 + 6} V${y - 4} H${x - 4}"/>`;
      }
      const dir = p.nodes.some(c => c.parent === n.id), text = n.label || n.id, fl = changed && (changed.add.includes(n.id) || changed.mark.includes(n.id)) ? " flash" : "";
      s += `<g class="sc-file ${e(toneOf(m))}${dir ? " dir" : ""}${fl}" data-item="${e(n.id)}"><text x="${x}" y="${y}">${e(text)}</text>`;
      if (m && m.text) { const cw = W(m.text, 10, {bold: true}) + 14; s += chip(x + W(text, 12.5, {mono: true, bold: dir}) + 12 + cw / 2, y - 4, m.text, m.tone); }
      s += "</g>";
    });
    return s + "</svg>";
  }

  // ------------------------------------------------------------- table (the card's tables, as the picture)
  function tableLayout(p, spec) {
    const all = SCENE.states(spec), T = {};
    let rowsMax = {};
    for (const name of p.tables) {
      // every cell is measured bold: the key column always is, and a toned cell is too (#1276)
      const cols = (spec.tables[name] || {}).columns || [];
      const widths = cols.map((c, i) => Math.max(W(c, 12) + 18, ...all.map(st => Math.max(0, ...((st.tables[name] || {rows: []}).rows.map(r => W(r[i] ?? "", 12.5, {bold: true}) + 18))))));
      rowsMax[name] = Math.max(1, ...all.map((st, k) => (st.tables[name] || {rows: []}).rows.length
        + (k ? Math.max(0, SCENEDRAW_GONE(spec, k, name)) : 0)));
      T[name] = {cols, widths, w: widths.reduce((a, b) => a + b, 0)};
    }
    // a table's title (12 px, above it) can be wider than the table: keep it inside the drawing, measured bold
    // to leave room whatever weight the theme gives it (#1589)
    const right = Math.max(...Object.values(T).map(t => t.w), ...p.tables.map(name => W(name, 12, {bold: true}) + 4)), RH = 24;
    let y = 0;
    for (const name of p.tables) { T[name].y = y; y += 20 + RH + rowsMax[name] * RH + 16; }
    const lanes = p.refs.length ? Math.max(1, ...all.map(st => refArrows(p, spec, T, st, RH).length)) : 0;
    return {T, RH, right, gutter: right + 16, w: right + (lanes ? 16 + lanes * 12 + 6 : 4), h: y - 10};
  }
  // rows a step deletes are still drawn that step, struck through: count them for the height
  function SCENEDRAW_GONE(spec, k, name) {
    const ch = ((spec.simulate[k - 1] || {}).tables || {})[name];
    return ch && Array.isArray(ch.del) ? ch.del.length : 0;
  }
  // The arrows for one state: a row whose ref column names a row of the target table points at it.
  // Each runs out of its row's right edge into the gutter, along its own lane there, and back into the
  // target row's right edge: never over a cell.
  function refArrows(p, spec, T, st, RH) {
    const rowY = (name, key) => {
      const t = st.tables[name]; if (!t) return null;
      const i = t.rows.findIndex(r => String(r[0]) === String(key));
      return i < 0 ? null : T[name].y + 20 + RH + i * RH + RH / 2;
    };
    const out = [];
    for (const ref of p.refs) for (const r of (st.tables[ref.table] || {rows: []}).rows) {
      const y1 = rowY(ref.table, r[0]), y2 = rowY(ref.target, r[ref.col]);
      if (y1 != null && y2 != null && y1 !== y2) out.push({y1, y2, x1: T[ref.table].w, x2: T[ref.target].w, from: `${ref.table}/${r[0]}`, to: `${ref.target}/${r[ref.col]}`});
    }
    return out.sort((a, b) => Math.abs(a.y2 - a.y1) - Math.abs(b.y2 - b.y1));   // short ones nearest the tables
  }
  function tableSvg(p, spec, st, changed, sim) {
    const L = p._l || (p._l = tableLayout(p, spec)), RH = L.RH;
    const prev = changed && sim && sim.k ? SIMSTEPS.stateAt(spec, sim.k - 1).state : null;
    let s = svgOpen(L.w, L.h, "sc-table");
    for (const name of p.tables) {
      const T = L.T[name], t = st.tables[name] || {columns: T.cols, rows: []}, y0 = T.y;
      const gone = changed ? (changed.gone[name] || []) : [];
      const refCols = p.refs.filter(r => r.table === name).map(r => r.col);
      s += `<text class="sc-ttitle" x="0" y="${y0 + 13}">${e(name)}</text><g class="sc-tab" data-table="${e(name)}">`;
      s += `<rect class="sc-tbox" x="0.5" y="${y0 + 20.5}" width="${T.w - 1}" height="${RH * (1 + t.rows.length + gone.length)}" rx="5"/>`;
      let x = 0;
      T.cols.forEach((c, i) => { s += `<text class="sc-th" x="${x + 9}" y="${y0 + 20 + 16}">${e(c)}${refCols.includes(i) ? " →" : ""}</text>`; x += T.widths[i]; });
      const row = (r, j, cls) => {
        const y = y0 + 20 + RH + j * RH, before = prev && prev.tables[name] && prev.tables[name].rows.find(q => String(q[0]) === String(r[0]));
        let g = `<line class="sc-tline2" x1="1" x2="${T.w - 1}" y1="${y}" y2="${y}"/>`, cx = 0;
        const rowTone = st.mark[`${name}\u0000${r[0]}`];
        T.cols.forEach((c, i) => {
          const tone = cls ? "" : typeof rowTone === "string" ? rowTone : rowTone && typeof rowTone === "object" ? rowTone[c] || "" : "";
          const chg = !cls && changed && (changed.rows[name] || []).includes(String(r[0])) && (!before || String(before[i] ?? "") !== String(r[i] ?? ""));
          g += `<g class="sc-td ${e(tone)}${chg ? " chg" : ""}${i === 0 ? " key" : ""}"><rect x="${cx + 1.5}" y="${y + 1.5}" width="${T.widths[i] - 3}" height="${RH - 3}" rx="3"/><text x="${cx + 9}" y="${y + 16}">${e(r[i] ?? "")}</text></g>`;
          cx += T.widths[i];
        });
        return `<g class="sc-tr ${cls}" data-row="${e(r[0])}">${g}</g>`;
      };
      t.rows.forEach((r, j) => { s += row(r, j, ""); });
      gone.forEach((r, j) => { s += row(r, t.rows.length + j, "gone"); });
      s += "</g>";
    }
    refArrows(p, spec, L.T, st, RH).forEach((a, i) => {
      const gx = L.gutter + i * 12, d = Math.sign(a.y2 - a.y1), r = 5;
      s += `<path class="sc-ref" data-from="${e(a.from)}" data-to="${e(a.to)}" d="M${a.x1 + 2} ${a.y1} H${gx - r} Q${gx} ${a.y1} ${gx} ${a.y1 + d * r} V${a.y2 - d * r} Q${gx} ${a.y2} ${gx - r} ${a.y2} H${a.x2 + 9}"/>`
        + `<path class="sc-refhead" d="M${a.x2 + 2} ${a.y2} l7 -4 v8 z"/>`;
    });
    return s + "</svg>";
  }

  // ------------------------------------------------------------- ladder
  function ladderLayout(p, spec) {
    const all = SCENE.states(spec), last = all[all.length - 1], ix = id => p.parties.findIndex(q => q.id === id);
    const boxW = Math.max(84, ...p.parties.map(q => Math.max(W(q.id, 12, {bold: true}), W(q.label === q.id ? "" : q.label, 10)) + 22));
    const chips = all.some(st => p.parties.some(q => st.mark[q.id]));
    let gap = Math.max(140, boxW + 24, ...p.parties.map(q => Math.max(0, ...all.map(st => st.mark[q.id] && st.mark[q.id].text ? W(st.mark[q.id].text, 10, {bold: true}) + 30 : 0))));
    // late: N (user, Dec 19): a message lands N rows below where it leaves, so it slopes across the ones sent
    // while it is on its way (CANCEL crossing 200 OK). Then every label sits at its message's start, and a
    // message never leaves from a row where one lands.
    const late = last.sent.some(f => f.late), timed = last.sent.some(f => f.time != null);
    for (const f of last.sent) {
      const span = Math.abs(ix(f.to) - ix(f.from)) || 1, lw = W(f.label || "", 11, {bold: true}) + 24;
      gap = Math.max(gap, (late ? 2 * lw + 8 : lw) / span);
    }
    const slot1 = [], slot2 = [], lands = new Set();
    let at = -1;
    for (const f of last.sent) {
      at++;
      while (lands.has(at)) at++;
      slot1.push(at); slot2.push(at + (f.late || 0));
      if (f.late) lands.add(at + f.late);
    }
    const rows = Math.max(1, ...slot2.map(x => x + 1));
    // a chip is centred on its party's lifeline: the first and last party's widest chip sets that side's margin,
    // where it is wider than the box (#1589)
    const chipW = i => Math.max(0, ...all.map(st => { const m = st.mark[(p.parties[i] || {}).id]; return m && m.text ? W(m.text, 10, {bold: true}) + 14 : 0; }));
    const top = chips ? 78 : 58, RH = 32, padL = Math.max(boxW, chipW(0)) / 2 + 8, padR = Math.max(boxW, chipW(p.parties.length - 1)) / 2 + 8;
    const tw = timed ? Math.max(...last.sent.map(f => f.time != null ? W(String(f.time), 10, {bold: true}) : 0)) + 16 : 0;
    const Y = k => top + k * RH + 12;
    return {boxW, gap, top, RH, chips, late, tw, X: i => tw + padL + i * gap, ix, y1: slot1.map(Y), y2: slot2.map(Y),
      w: tw + padL + padR + (p.parties.length - 1) * gap, h: top + rows * RH + 8};
  }
  const ladderMsg = (L, f, row, cls) => {
    const a = L.X(L.ix(f.from)), b = L.X(L.ix(f.to)), y = L.y1[row], y2 = L.y2[row], dir = Math.sign(b - a);
    const k = f.drop ? 0.72 : 1 - 3 / Math.abs(b - a), end = a + (b - a) * k, yEnd = y + (y2 - y) * k;
    const ang = Math.atan2(y2 - y, b - a), hx = -Math.cos(ang) * 9, hy = -Math.sin(ang) * 9, nx = Math.sin(ang) * 4.5, ny = -Math.cos(ang) * 4.5;
    const label = !f.label ? "" : L.late
      ? `<text class="sc-mlabel" x="${a + dir * 10}" y="${y - 6}" style="text-anchor:${dir > 0 ? "start" : "end"}">${e(f.label)}</text>`
      : `<text class="sc-mlabel" x="${(a + b) / 2}" y="${y - 6}">${e(f.label)}</text>`;
    return `<g class="sc-msg ${cls}${f.drop ? " drop" : ""}${f.late ? " late" : ""}" data-row="${row}"><line x1="${a}" y1="${y}" x2="${end.toFixed(1)}" y2="${yEnd.toFixed(1)}"${f.color && cls.includes("cur") ? ` style="stroke:${e(f.color)}"` : ""}/>`
      + (f.drop ? `<text class="sc-x" x="${end + dir * 7}" y="${y + 4.5}">✕</text><text class="sc-why" x="${end + dir * 7}" y="${y + 17}">${e(f.drop)}</text>`
        : `<path class="sc-head" d="M${end.toFixed(1)} ${yEnd.toFixed(1)} l${(hx + nx).toFixed(1)} ${(hy + ny).toFixed(1)} l${(-2 * nx).toFixed(1)} ${(-2 * ny).toFixed(1)} z"${f.color && cls.includes("cur") ? ` style="fill:${e(f.color)}"` : ""}/>`)
      + label + (f.time != null ? `<text class="sc-time" x="4" y="${y + 4}">${e(f.time)}</text>` : "") + "</g>";
  };
  function ladderSvg(p, spec, st, changed) {
    const L = p._l || (p._l = ladderLayout(p, spec));
    let s = svgOpen(L.w, L.h, "sc-ladder");
    p.parties.forEach((q, i) => {
      const x = L.X(i), sub = q.label === q.id ? "" : q.label;
      s += `<line class="sc-life" x1="${x}" x2="${x}" y1="42" y2="${L.h - 4}"/>`
        + `<g class="sc-party" data-item="${e(q.id)}"><rect x="${x - L.boxW / 2}" y="6" width="${L.boxW}" height="36" rx="6"/><text class="id" x="${x}" y="${sub ? 21 : 28}">${e(q.id)}</text>${sub ? `<text class="sub" x="${x}" y="35">${e(sub)}</text>` : ""}</g>`;
    });
    st.sent.forEach((f, i) => { s += ladderMsg(L, f, i, changed && changed.sent.includes(i) ? "cur" : ""); });
    p.parties.forEach((q, i) => { const m = st.mark[q.id]; if (m && m.text) s += chip(L.X(i), 56, m.text, m.tone, changed && changed.mark.includes(q.id) ? "flash" : ""); });
    return s + `<g class="sc-fx"></g></svg>`;
  }

  // ------------------------------------------------------------- terminal
  function termHtml(p, spec, st, changed) {
    const mine = r => p.key == null ? r : r && typeof r === "object" ? r[p.key] : null;   // two terminals: each step's run names them
    const total = SCENE.states(spec).pop().runs.map(mine).filter(Boolean).reduce((n, r) => n + (r.cmd ? 1 : 0) + (r.out ? String(r.out).replace(/\n$/, "").split("\n").length : 0), 0);
    const lines = Math.min(18, total + 1);
    let html = "";
    st.runs.forEach((r0, i) => {
      const r = mine(r0); if (!r) return;
      const cur = changed && (changed.runs.includes(i) || (p.key != null && changed.runs.includes(`${i}:${p.key}`))), cls = cur ? "cur" : "old";
      let out = e(String(r.out ?? "").replace(/\n$/, "")), cmd = e(r.cmd ?? "");
      if (cur) for (const [t, tone] of Object.entries(r.hl || {})) {
        const mark = `<mark class="sc-hl ${e(tone)}">${e(t)}</mark>`;
        out = out.split(e(t)).join(mark); cmd = cmd.split(e(t)).join(mark);
      }
      if (r.cmd) html += `<span class="${cls} cmd"><span class="ps">${e(p.prompt)}</span> ${cmd}</span>\n`;
      if (out) html += `<span class="${cls}">${out}</span>\n`;
    });
    html += `<span class="ps">${e(p.prompt)}</span> <span class="sc-cursor"></span>`;
    return `<div class="sc-term" style="--term-lines:${lines}">${p.host ? `<div class="sc-termbar">${e(p.host)}</div>` : ""}<pre>${html}</pre></div>`;
  }

  // ------------------------------------------------------------- the card
  const DRAW = {lanes: lanesSvg, ladder: ladderSvg, table: tableSvg, terminal: termHtml, tree: (p, ...a) => (p.layout === "graph" ? graphSvg : outlineSvg)(p, ...a)};
  function cardHtml(spec, i, k) {
    const errs = SCENE.cardErrors(spec);
    if (errs.length) return `<div class="show scenecard err"><div class="t">▶ ${e(spec.title || "Show in action")}</div>
      <div class="muted">scene error: ${e(errs[0])}${errs.length > 1 ? ` (and ${errs.length - 1} more)` : ""}</div></div>`;
    const types = SCENE.parts(spec).map(s => s.type);
    return `<div class="show scenecard" data-show="${i}" data-scene="${k}" data-types="${e(types.join(" "))}"><div class="t">▶ ${e(spec.title || "Show in action")}</div>
      ${spec.text ? `<div class="muted">${e(spec.text)}</div>` : ""}
      <div class="scenebox${types.length > 1 ? " pair" : ""}" role="img" aria-label="${e(spec.title || "scene")}">${types.map((t, j) => `<div class="scenepart" data-part="${j}" data-type="${e(t)}"></div>`).join("")}</div>
      <div class="stagenote"><b>${NOTE}</b> ${e(spec.simplifies)}</div>
      <div class="row"><button data-mode="sim">▶ Simulate</button><button data-mode="stop" disabled>■ Stop</button>
        <button class="stagebig" title="Open this card in its own large window">⛶ Open large</button><span class="status"></span></div>
      <div class="simsteps" hidden></div></div>`;
  }
  const parsed = (card, spec) => card._scene && card._scene.spec === spec ? card._scene.ps : (card._scene = {spec, ps: SCENE.parts(spec).map(sc => SCENE.parse(sc, spec))}).ps;
  function draw(card, spec, state, changed, sim) {
    parsed(card, spec).forEach((p, j) => {
      const el = card.querySelector(`.scenepart[data-part="${j}"]`); if (!el) return;
      el.innerHTML = DRAW[p.type](p, spec, state, changed, sim);
      const pre = el.querySelector(".sc-term pre"); if (pre) pre.scrollTop = pre.scrollHeight;   // the newest lines, as a terminal shows them
    });
  }
  // A message on its way: a dot with its label, from one party (or lanes item) to the other. On a ladder the
  // arrow is drawn as the dot goes; it settles into the history when the step does.
  function frame(card, spec, sim, f) {
    const ps = parsed(card, spec), j = ps.findIndex(p => p.sends && p.sends.has(String(f.path[0]))); if (j < 0) return;
    const p = ps[j], el = card.querySelector(`.scenepart[data-part="${j}"]`), fx = el && el.querySelector(".sc-fx"); if (!fx) return;
    let a, b, line = null;
    if (p.type === "ladder") {
      const L = p._l, sent = SIMSTEPS.stateAt(spec, sim.k - 1).state.sent.length;
      const steps = spec.simulate[sim.k - 1].send || [], i = steps.findIndex((g, n) => !(sim._sent || []).includes(n) && String(g.from) === f.path[0] && String(g.to) === f.path[1] && (g.label || "") === f.label);
      (sim._sent ||= []).push(i);
      const row = sent + Math.max(0, i), y = L.y1[row], y2 = L.y2[row];
      a = {x: L.X(L.ix(f.path[0])), y}; b = {x: L.X(L.ix(f.path[1])), y: y2};
      if (f.drop) b = {x: a.x + (b.x - a.x) * 0.72, y};
      line = document.createElementNS(NS, "line");
      line.setAttribute("class", "sc-going"); line.setAttribute("x1", a.x); line.setAttribute("y1", y); line.setAttribute("x2", a.x); line.setAttribute("y2", y);
      if (f.color) line.style.stroke = f.color;
      fx.appendChild(line);
    } else { a = lanesCentre(p, f.path[0]); b = lanesCentre(p, f.path[1]); if (!a || !b) return; }
    const g = document.createElementNS(NS, "g");
    g.setAttribute("class", "sc-dot");
    if (f.color) g.style.setProperty("--pkt", f.color);
    g.innerHTML = `<circle r="6"/>${p.type !== "ladder" && f.label ? `<text y="-10">${e(f.label)}</text>` : ""}`;
    fx.appendChild(g);
    const t0 = performance.now(), dur = f.speed;
    const tick = now => {
      if (!g.isConnected) return;
      const t = Math.min(1, (now - t0) / dur), k = t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2;
      const x = a.x + (b.x - a.x) * k, y = a.y + (b.y - a.y) * k;
      g.setAttribute("transform", `translate(${x.toFixed(1)},${y.toFixed(1)})`);
      if (line) { line.setAttribute("x2", x.toFixed(1)); line.setAttribute("y2", y.toFixed(1)); }
      if (t < 1) return requestAnimationFrame(tick);
      sim.timers.push(setTimeout(() => g.remove(), 200));
    };
    requestAnimationFrame(tick);
  }
  // The drawing surface sim.js plays a scene card's steps on.
  function surface(card, spec) {
    return {
      draw: (sim, state, changed) => draw(card, spec, state, changed, sim),
      frame: (sim, f) => frame(card, spec, sim, f),
      clear: sim => { if (sim) sim._sent = []; card.querySelectorAll(".sc-fx").forEach(x => { x.innerHTML = ""; }); },
      stop: () => draw(card, spec, SIMSTEPS.stateAt(spec, 0).state, null, null),
    };
  }
  // Draw every scene card in `root` at rest (its start state) and wire "Open large".
  function mountAll(root, specs, labId) {
    root.querySelectorAll(".scenecard[data-show]").forEach(card => {
      const spec = specs[+card.dataset.show]; if (!spec) return;
      draw(card, spec, SIMSTEPS.stateAt(spec, 0).state, null, null);
      const big = card.querySelector(".stagebig");
      if (big) {
        if (!labId) big.hidden = true;
        else big.onclick = () => window.open(`/stage.html#${encodeURIComponent(labId)}/${card.dataset.scene}/${encodeURIComponent(spec.title || "")}`,
          `pyite-scene-${labId}-${card.dataset.scene}`);
      }
    });
  }
  return {cardHtml, draw, surface, mountAll, NOTE, W};
})();

// A ```show card with a scene, for app.js's Markdown renderer. `specs` is SHOW_SPECS after this card was
// pushed; k counts the cards with a stage or a scene before it (the Open large window's index).
function sceneCardHtml(spec, i, specs) {
  const k = specs.slice(0, i).filter(s => s && (s.stage || s.scene)).length;
  return SCENEDRAW.cardHtml(spec, i, k);
}
