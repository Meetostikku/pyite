"""Scene cards (WORKBOOK_ICD §6.1 "Scenes"): a ```show card with a `scene:` draws a picture that is not
a network (lanes, tree, table, ladder, terminal, or a terminal paired with one other) and plays its
captioned steps on it. This checks a card the way labctl/ui/scene.js SCENE.cardErrors does; the two
read the same YAML the same way (labctl/tests/test_scene.py runs both)."""
from __future__ import annotations

import re

TYPES = ("lanes", "tree", "table", "ladder", "terminal")
TONES = ("ok", "info", "warn", "bad", "muted")
LIMITS = {"lanes": 8, "slots": 8, "items": 32, "laneLabel": 16, "slotLabel": 24, "itemText": 24, "chip": 24,
          "treeNodes": 16, "rows": 4, "nodeLabel": 24, "pin": 16, "tables": 3, "tableRows": 12, "columns": 6,
          "cell": 32, "tableTitle": 60, "parties": 6, "partyLabel": 20, "messages": 16, "message": 40, "drop": 24, "host": 40,
          "prompt": 24, "runLines": 12, "lineLen": 100, "termLines": 60, "steps": 12, "from": 100, "time": 16,
          "late": 3}
STEP_KEYS = ("caption", "send", "mark", "add", "del", "pins", "run", "tables")
FRAME_KEYS = ("from", "to", "label", "color", "at", "speed", "drop", "pdu", "new", "tag", "time", "late")
ID_RE = re.compile(r"^[A-Za-z0-9_.@-]+$")


def _js(v) -> str:
    """A value as JavaScript's String() writes it, so messages match scene.js."""
    if v is None:
        return "null"
    if v is True or v is False:
        return "true" if v else "false"
    if isinstance(v, float) and v.is_integer():
        return str(int(v))
    return str(v)


def _from_ok(v) -> bool:
    return isinstance(v, str) and bool(v.strip()) and len(v) <= LIMITS["from"]


def _obj(v) -> bool:
    return isinstance(v, dict)


def _id_label(v):
    if isinstance(v, str):
        return (v, v)
    if _obj(v) and len(v) == 1:
        k, val = next(iter(v.items()))
        return (_js(k), _js(val))
    return None


def _unknown(where, v, keys) -> list[str]:
    bad = [k for k in v if k not in keys]
    return [f"{where}: unknown key(s) {', '.join(map(str, bad))}"] if bad else []


def _dup(errors, where, ids):
    seen = set()
    for i in ids:
        if i in seen:
            errors.append(f"{where}: '{i}' is there twice")
        seen.add(i)


def parse(sc, spec) -> dict:
    """One scene: its type, errors, and what a step may name (as SCENE.parse)."""
    errors: list[str] = []
    p = {"type": None, "errors": errors, "items": [], "hideable": set(), "pins": [], "pinTargets": set(),
         "sends": None, "run": False}
    if not _obj(sc):
        errors.append("scene must be a mapping with a type")
        return p
    typ = sc.get("type")
    if typ not in TYPES:
        errors.append(f"scene type '{_js(typ)}' is not one of {', '.join(TYPES)}")
        return p
    p["type"] = typ
    items = p["items"]
    if sc.get("from") is not None and not _from_ok(sc["from"]):
        errors.append(f"from: one line (at most {LIMITS['from']} characters) naming the real run")
    if typ == "lanes":
        errors += _unknown("scene (lanes)", sc, ("type", "lanes", "slots", "items", "from"))
        lanes = [_id_label(x) for x in sc["lanes"]] if isinstance(sc.get("lanes"), list) else None
        slots = [_id_label(x) for x in sc["slots"]] if isinstance(sc.get("slots"), list) else None
        if not lanes or None in lanes:
            errors.append("lanes: a list of lane names (or {name: label})")
        if not slots or None in slots:
            errors.append("slots: a list of column names (or {name: label}), in order")
        lanes = [x for x in lanes or [] if x]
        slots = [x for x in slots or [] if x]
        if len(lanes) > LIMITS["lanes"]:
            errors.append(f"{len(lanes)} lanes (at most {LIMITS['lanes']})")
        if len(slots) > LIMITS["slots"]:
            errors.append(f"{len(slots)} slots (at most {LIMITS['slots']})")
        for i, lbl in lanes:
            if not ID_RE.match(i):
                errors.append(f"lane '{i}': use letters, digits, '_', '.', '@' and '-'")
            if len(lbl) > LIMITS["laneLabel"]:
                errors.append(f"lane '{i}': label is over {LIMITS['laneLabel']} characters")
        for i, lbl in slots:
            if not ID_RE.match(i):
                errors.append(f"slot '{i}': use letters, digits, '_', '.', '@' and '-'")
            if len(lbl) > LIMITS["slotLabel"]:
                errors.append(f"slot '{i}': label is over {LIMITS['slotLabel']} characters")
        _dup(errors, "lanes", [x[0] for x in lanes])
        _dup(errors, "slots", [x[0] for x in slots])
        lane_ids, slot_ids = [x[0] for x in lanes], [x[0] for x in slots]
        if sc.get("items") is None:
            for ln in lane_ids:
                for sl in slot_ids:
                    items.append(f"{ln}.{sl}")
        elif not isinstance(sc["items"], list):
            errors.append("items: a list of {id, lane, at, span, text}")
        else:
            used: dict = {}
            for n, it in enumerate(sc["items"], 1):
                where = f"item {n}"
                if not _obj(it):
                    errors.append(f"{where}: a mapping {{id, lane, at, span, text}}")
                    continue
                errors += _unknown(where, it, ("id", "lane", "at", "span", "text", "hidden"))
                iid = "" if it.get("id") is None else _js(it["id"])
                at = slot_ids.index(_js(it.get("at"))) if _js(it.get("at")) in slot_ids else -1
                span = 1 if it.get("span") is None else it["span"]
                if not ID_RE.match(iid):
                    errors.append(f"{where}: needs an id (letters, digits, '_', '.', '@', '-')")
                if _js(it.get("lane")) not in lane_ids:
                    errors.append(f"{where}: lane '{_js(it.get('lane'))}' is not one of the lanes")
                if at < 0:
                    errors.append(f"{where}: at '{_js(it.get('at'))}' is not one of the slots")
                ok_span = isinstance(span, int) and not isinstance(span, bool) and span >= 1
                if not ok_span or at + span > len(slot_ids):
                    errors.append(f"{where}: span {_js(span)} doesn't fit the slots")
                if it.get("text") is not None and len(_js(it["text"])) > LIMITS["itemText"]:
                    errors.append(f"{where}: text is over {LIMITS['itemText']} characters")
                if at >= 0 and ok_span:
                    for k in range(at, at + span):
                        c = f"{_js(it.get('lane'))}/{k}"
                        if c in used:
                            errors.append(f"{where}: overlaps {used[c]} in lane {_js(it.get('lane'))}")
                        else:
                            used[c] = iid
                items.append(iid)
                if it.get("hidden"):
                    p["hideable"].add(iid)
            if len(items) > LIMITS["items"]:
                errors.append(f"{len(items)} items (at most {LIMITS['items']})")
            _dup(errors, "items", items)
        p["pins"] = ["now"]
        p["pinTargets"] = set(slot_ids)
        p["sends"] = set(items)
    elif typ == "tree":
        errors += _unknown("scene (tree)", sc, ("type", "layout", "rows", "nodes", "pins", "from"))
        layout = sc.get("layout", "outline") if sc.get("layout") is not None else "outline"
        if layout not in ("graph", "outline"):
            errors.append(f"layout '{_js(layout)}' is not graph or outline")
        rows = [_js(r) for r in sc["rows"]] if layout == "graph" and isinstance(sc.get("rows"), list) else []
        if layout == "graph" and (not rows or len(rows) > LIMITS["rows"]):
            errors.append(f"rows: 1-{LIMITS['rows']} row names (one per branch), top first")
        if layout == "outline" and sc.get("rows") is not None:
            errors.append("rows: only a graph has rows")
        nodes = sc.get("nodes") if isinstance(sc.get("nodes"), list) else None
        if not nodes:
            errors.append("nodes: a list of {id, label, ...}")
        seen: list = []
        parent_of: dict = {}
        for n, nd in enumerate(nodes or [], 1):
            where = f"node {n}"
            if not _obj(nd):
                errors.append(f"{where}: a mapping {{id, label, ...}}")
                continue
            errors += _unknown(where, nd, ("id", "label", "row", "parents", "hidden") if layout == "graph"
                               else ("id", "label", "parent", "hidden"))
            nid = "" if nd.get("id") is None else _js(nd["id"])
            if not ID_RE.match(nid):
                errors.append(f"{where}: needs an id (letters, digits, '_', '.', '@', '-')")
            if nd.get("label") is not None and len(_js(nd["label"])) > LIMITS["nodeLabel"]:
                errors.append(f"node '{nid}': label is over {LIMITS['nodeLabel']} characters")
            if layout == "graph":
                if (_js(nd["row"]) if nd.get("row") is not None else None) not in rows:
                    errors.append(f"node '{nid}': row '{_js(nd.get('row'))}' is not one of the rows")
                ps = nd.get("parents")
                ps = [] if ps is None else [_js(x) for x in ps] if isinstance(ps, list) else [_js(ps)]
                if len(ps) > 2:
                    errors.append(f"node '{nid}': at most two parents (a merge)")
                for q in ps:
                    if q not in seen:
                        errors.append(f"node '{nid}': parent '{q}' must come earlier in nodes")
                parent_of[nid] = None
            elif nd.get("parent") is not None:
                par = _js(nd["parent"])
                if par not in seen:
                    errors.append(f"node '{nid}': parent '{par}' must come earlier in nodes")
                else:
                    anc, a = [], seen[-1] if seen else None
                    while a is not None:
                        anc.append(a)
                        a = parent_of.get(a)
                    if par not in anc:
                        errors.append(f"node '{nid}': list it right after its parent '{par}' or that parent's other children")
                parent_of[nid] = par
            else:
                parent_of[nid] = None
            if nid in seen:
                errors.append(f"nodes: '{nid}' is there twice")
            seen.append(nid)
            items.append(nid)
            if nd.get("hidden"):
                p["hideable"].add(nid)
        if len(items) > LIMITS["treeNodes"]:
            errors.append(f"{len(items)} nodes (at most {LIMITS['treeNodes']})")
        p["pinTargets"] = set(items)
        if sc.get("pins") is not None:
            if layout != "graph" or not _obj(sc["pins"]):
                errors.append("pins: {name: tone}, on a graph only")
            else:
                for k, v in sc["pins"].items():
                    if v not in TONES:
                        errors.append(f"pin '{k}': tone '{_js(v)}' is not one of {', '.join(TONES)}")
        p["pins"] = None if layout == "graph" else []
    elif typ == "table":
        errors += _unknown("scene (table)", sc, ("type", "refs", "from"))
        tables = spec.get("tables") if _obj(spec) and _obj(spec.get("tables")) else {}
        names = [_js(t) for t in tables]
        if not names:
            errors.append("a table scene draws the card's tables: give tables:")
        if len(names) > LIMITS["tables"]:
            errors.append(f"{len(names)} tables (at most {LIMITS['tables']})")
        for t in names:
            items.append(t)
            if len(t) > LIMITS["tableTitle"]:   # drawn above its table, which grows to fit it (#1589)
                errors.append(f"table '{t}': title is over {LIMITS['tableTitle']} characters")
            cols = (tables.get(t) or {}).get("columns") if _obj(tables.get(t)) else None
            if isinstance(cols, list) and len(cols) > LIMITS["columns"]:
                errors.append(f"table '{t}': {len(cols)} columns (at most {LIMITS['columns']})")
        p["tables"] = names
        refs = sc.get("refs")
        if refs is not None:
            if not _obj(refs):
                errors.append("refs: {<table>: {<column>: <table it points into>}}")
            else:
                for t, cols in refs.items():
                    if t not in names:
                        errors.append(f"refs: '{t}' is not one of the tables")
                        continue
                    if not _obj(cols):
                        errors.append(f"refs '{t}': {{<column>: <table>}}")
                        continue
                    have = (tables.get(t) or {}).get("columns") or []
                    for col, target in cols.items():
                        if col not in have:
                            errors.append(f"refs '{t}': '{col}' is not one of its columns")
                        elif have.index(col) == 0:
                            errors.append(f"refs '{t}': '{col}' is the row key; refer from another column")
                        if _js(target) not in names:
                            errors.append(f"refs '{t}'.{col}: '{_js(target)}' is not one of the tables")
    elif typ == "ladder":
        errors += _unknown("scene (ladder)", sc, ("type", "parties", "from"))
        ps = [_id_label(x) for x in sc["parties"]] if isinstance(sc.get("parties"), list) else None
        if ps is None or None in ps:
            errors.append("parties: a list of names (or {name: label}), left to right")
        ps = [x for x in ps or [] if x]
        if not 2 <= len(ps) <= LIMITS["parties"]:
            errors.append(f"{len(ps)} parties (2-{LIMITS['parties']})")
        for i, lbl in ps:
            if not ID_RE.match(i):
                errors.append(f"party '{i}': use letters, digits, '_', '.', '@' and '-'")
            if len(lbl) > LIMITS["partyLabel"]:
                errors.append(f"party '{i}': label is over {LIMITS['partyLabel']} characters")
        _dup(errors, "parties", [x[0] for x in ps])
        items += [x[0] for x in ps]
        p["sends"] = set(items)
    elif typ == "terminal":
        errors += _unknown("scene (terminal)", sc, ("type", "id", "host", "prompt", "from"))
        # two terminals side by side (user, Dec 19): each has an id, and a step's run: is {<id>: {cmd, out, hl}}
        raw = spec.get("scene") if _obj(spec) else None
        if isinstance(raw, list) and sum(1 for x in raw if _obj(x) and x.get("type") == "terminal") == 2:
            p["key"] = "" if sc.get("id") is None else _js(sc["id"])
            if not ID_RE.match(p["key"]):
                errors.append("a terminal in a pair of two terminals needs an id: (letters, digits, '_', '.', '@' and '-')")
        host = "" if sc.get("host") is None else _js(sc["host"])
        prompt = "$" if sc.get("prompt") is None else _js(sc["prompt"])
        if len(host) > LIMITS["host"]:
            errors.append(f"host is over {LIMITS['host']} characters")
        if not prompt or len(prompt) > LIMITS["prompt"]:
            errors.append(f"prompt: 1-{LIMITS['prompt']} characters")
        p["run"] = True
    return p


def _chip_errs(where, v) -> list[str]:
    if v is None:
        return []
    if isinstance(v, str):
        return [f"{where}: '{v}' is over {LIMITS['chip']} characters"] if len(v) > LIMITS["chip"] else []
    if not _obj(v):
        return [f"{where}: a mark is text, a tone, {{text, tone}} or null"]
    out = _unknown(where, v, ("text", "tone"))
    if v.get("tone") is not None and v["tone"] not in TONES:
        out.append(f"{where}: tone '{_js(v['tone'])}' is not one of {', '.join(TONES)}")
    if v.get("text") is not None and len(_js(v["text"])) > LIMITS["chip"]:
        out.append(f"{where}: '{_js(v['text'])}' is over {LIMITS['chip']} characters")
    return out


def _table_states(spec):
    """Each card table's rows after each step (sim.js SIMSTEPS: set adds or replaces by key, del removes)."""
    tabs = {n: [list(r) for r in (t.get("rows") or []) if isinstance(r, list)]
            for n, t in (spec.get("tables") or {}).items() if _obj(t)}
    yield 0, tabs
    for k, st in enumerate(spec.get("simulate") or [], 1):
        for name, ch in ((st or {}).get("tables") or {}).items() if _obj((st or {}).get("tables")) else []:
            rows = tabs.get(name)
            if rows is None or not _obj(ch):
                continue
            for key in ch.get("del") or []:
                for i, r in enumerate(rows):
                    if _js(r[0]) == _js(key):
                        del rows[i]
                        break
            for r in ch.get("set") or []:
                if not isinstance(r, list) or not r:
                    continue
                i = next((i for i, x in enumerate(rows) if _js(x[0]) == _js(r[0])), None)
                if i is None:
                    rows.append(list(r))
                else:
                    rows[i] = list(r)
        yield k, tabs


def scene_card_errors(spec) -> list[str]:
    """Errors in a card with a scene (the same as scene.js SCENE.cardErrors), without the card's title."""
    if not _obj(spec):
        return ["show block must be a mapping"]
    errs: list[str] = []
    raw = spec.get("scene")
    lst = raw if isinstance(raw, list) else [] if raw is None else [raw]
    if isinstance(raw, list):
        if len(lst) != 2:
            errs.append("a paired scene is a list of two scenes")
        elif _obj(lst[0]) and _obj(lst[1]) and lst[0].get("type") == lst[1].get("type") != "terminal":
            errs.append("a paired scene is two different types, or two terminals")
        elif _obj(lst[0]) and _obj(lst[1]) and lst[0].get("type") == lst[1].get("type") == "terminal" \
                and lst[0].get("id") is not None and _js(lst[0]["id"]) == _js(lst[1].get("id")):
            errs.append("the two terminals need different ids")
    ps = [parse(sc, spec) for sc in lst]
    for p in ps:
        errs += p["errors"]
    for k in ("stage", "engine", "live"):
        if spec.get(k) is not None:
            errs.append(f"a scene card has no {k}: (ICD §6.1 \"Scenes\")")
    if not isinstance(spec.get("simplifies"), str) or not spec["simplifies"].strip():
        errs.append("a scene card says what it simplifies (simplifies: one sentence)")
    sim = spec.get("simulate")
    if not isinstance(sim, list) or not sim or not all(
            _obj(s) and isinstance(s.get("caption"), str) and s["caption"].strip() for s in sim):
        errs.append("a scene card plays captioned steps (simulate: entries, each with a caption)")
        return errs
    if not 2 <= len(sim) <= LIMITS["steps"]:
        errs.append(f"{len(sim)} steps (2-{LIMITS['steps']})")
    if errs:
        return errs
    items, hide, pin_t, sends = set(), set(), set(), set()
    pin_names: list = []
    any_pin = run = takes_send = False
    all_ids: list = []
    for p in ps:
        items |= set(p["items"])
        all_ids += p["items"]
        hide |= p["hideable"]
        pin_t |= p["pinTargets"]
        if p["pins"] is None:
            any_pin = True
        else:
            pin_names += p["pins"]
        if p["sends"] is not None:
            takes_send = True
            sends |= p["sends"]
        run = run or p["run"]
    if len(ps) == 2:
        seen = set()
        for i in all_ids:
            if i in seen:
                errs.append(f"'{i}' names an item in both scenes of the pair")
            seen.add(i)
    table = next((p for p in ps if p["type"] == "table"), None)
    start = {} if spec.get("start") is None else spec["start"]
    if not _obj(start):
        errs.append("start: {mark, pins}")
    else:
        errs += _unknown("start", start, ("mark", "pins"))

    def mark_errs(where, d):
        if d is None:
            return
        if not _obj(d):
            errs.append(f"{where}: mark is {{item: chip}}")
            return
        for iid, v in d.items():
            iid = _js(iid)
            if table and iid in table["tables"]:
                if not _obj(v):
                    errs.append(f"{where} '{iid}': {{<row key>: tone | {{<column>: tone}} | null}}")
                    continue
                cols = ((spec.get("tables") or {}).get(iid) or {}).get("columns") or []
                for row, t in v.items():
                    row = _js(row)
                    if t is None:
                        continue
                    if isinstance(t, str):
                        if t not in TONES:
                            errs.append(f"{where} '{iid}' row '{row}': tone '{t}' is not one of {', '.join(TONES)}")
                    elif _obj(t):
                        for c, tt in t.items():
                            if c not in cols:
                                errs.append(f"{where} '{iid}' row '{row}': '{c}' is not one of its columns")
                            if tt is not None and tt not in TONES:
                                errs.append(f"{where} '{iid}' row '{row}': tone '{_js(tt)}' is not one of {', '.join(TONES)}")
                    else:
                        errs.append(f"{where} '{iid}' row '{row}': a tone or {{column: tone}}")
                continue
            if iid not in items:
                errs.append(f"{where}: '{iid}' is not an item in the scene")
                continue
            errs.extend(_chip_errs(f"{where} '{iid}'", v))

    def pin_scene(k):   # the scene that names the pin (lanes: now), or else a graph, which takes any name
        return next((p for p in ps if isinstance(p["pins"], list) and k in p["pins"]), None) or \
            next((p for p in ps if p["pins"] is None), None)

    def pin_errs(where, d):
        if d is None:
            return
        if not _obj(d):
            errs.append(f"{where}: pins is {{name: item}}")
            return
        for k, v in d.items():
            k = _js(k)
            p = pin_scene(k)
            if p is None:
                errs.append(f"{where}: '{k}' is not a pin here" + (f" ({', '.join(pin_names)})" if pin_names else ""))
                continue
            if p["pins"] is None and len(k) > LIMITS["pin"]:
                errs.append(f"{where}: pin '{k}' is over {LIMITS['pin']} characters")
            if v is not None and _js(v) not in p["pinTargets"]:
                errs.append(f"{where}: pin '{k}' points at '{_js(v)}', which is not in the {p['type']} scene")

    if _obj(start):
        mark_errs("start mark", start.get("mark"))
        pin_errs("start pins", start.get("pins"))
    messages = 0
    terms = [p for p in ps if p["type"] == "terminal"]
    terms2 = len(terms) == 2
    term_keys = [p.get("key", "") for p in terms] if terms2 else [""]
    tstate = {k: {"lines": 0, "runs": 0} for k in term_keys}

    def check_run(where, r, t):
        w = where if " run" in where else f"{where} run"
        if not _obj(r):
            errs.append(f"{w}: {{cmd, out, hl}}")
            return
        errs.extend(_unknown(w, r, ("cmd", "out", "hl", "from")))
        if r.get("from") is not None and not _from_ok(r["from"]):
            errs.append(f"{w} from: one line (at most {LIMITS['from']} characters) naming the real run")
        cmd = "" if r.get("cmd") is None else _js(r["cmd"])
        out = "" if r.get("out") is None else re.sub(r"\n$", "", _js(r["out"]))
        # a run with only hl: moves the highlight on the output already shown, and prints nothing (#1363)
        again = not cmd and not out and r.get("hl") is not None and t["runs"] > 0
        if not cmd and not out and not again:
            errs.append(f"{w}: needs a cmd, an out, or both (or only hl: to move the highlight)")
        if not t["runs"] and not cmd:
            errs.append(f"{w}: the first run needs a cmd")
        lines = out.split("\n") if out else []
        if len(lines) > LIMITS["runLines"]:
            errs.append(f"{w}: {len(lines)} output lines (at most {LIMITS['runLines']}); trim it to what matters")
        for line in [cmd, *lines]:
            if len(line) > LIMITS["lineLen"]:
                errs.append(f"{w}: a line is over {LIMITS['lineLen']} characters: '{line[:30]}…'")
        t["lines"] += len(lines) + (1 if cmd else 0)
        t["runs"] += 1
        shown = t.get("last", "") if again else cmd + "\n" + out
        if not again:
            t["last"] = shown
        hl = r.get("hl")
        if hl is not None:
            if not _obj(hl):
                errs.append(f"{w} hl: {{<text in the output>: tone}}")
            else:
                for tx, tone in hl.items():
                    tx = _js(tx)
                    if tone not in TONES:
                        errs.append(f"{w} hl '{tx}': tone '{_js(tone)}' is not one of {', '.join(TONES)}")
                    if tx not in shown:
                        errs.append(f"{w} hl: '{tx}' is not in the output above" if again
                                    else f"{w} hl: '{tx}' is not in this step's command or output")
    for j, s in enumerate(sim, 1):
        where = f"step {j}"
        errs += [e + " (scene steps take " + ", ".join(STEP_KEYS[1:]) + ")" for e in _unknown(where, s, STEP_KEYS)]
        mark_errs(f"{where} mark", s.get("mark"))
        pin_errs(f"{where} pins", s.get("pins"))
        for k in ("add", "del"):
            if s.get(k) is None:
                continue
            if not isinstance(s[k], list):
                errs.append(f"{where} {k}: a list of item ids")
                continue
            for iid in s[k]:
                if _js(iid) not in hide:
                    errs.append(f"{where} {k}: '{_js(iid)}' is not an item declared hidden: true")
        if s.get("send") is not None:
            if not takes_send:
                errs.append(f"{where}: send: needs a ladder or lanes scene")
            elif not isinstance(s["send"], list):
                errs.append(f"{where}: send is a list of messages")
            else:
                for k, f in enumerate(s["send"], 1):
                    w = f"{where} message {k}"
                    if not _obj(f):
                        errs.append(f"{w}: a mapping {{from, to, label}}")
                        continue
                    errs += _unknown(w, f, FRAME_KEYS)
                    a, b = _js(f.get("from")), _js(f.get("to"))
                    if a not in sends or b not in sends:
                        errs.append(f"{w}: from and to must be in the scene ({', '.join(x for x in (a, b) if x not in sends)})")
                    elif a == b:
                        errs.append(f"{w}: from and to are the same; mark the item instead")
                    elif not any(p["sends"] is not None and a in p["sends"] and b in p["sends"] for p in ps):
                        errs.append(f"{w}: from and to are in different scenes of the pair")
                    if f.get("label") is not None and len(_js(f["label"])) > LIMITS["message"]:
                        errs.append(f"{w}: label is over {LIMITS['message']} characters")
                    if f.get("drop") is not None and len(_js(f["drop"])) > LIMITS["drop"]:
                        errs.append(f"{w}: drop reason is over {LIMITS['drop']} characters")
                    if f.get("time") is not None or f.get("late") is not None:
                        if not any(p["type"] == "ladder" and a in p["sends"] for p in ps):
                            errs.append(f"{w}: time: and late: are for ladder messages")
                        t = f.get("time")
                        if t is not None and (isinstance(t, bool) or not isinstance(t, (str, int, float))
                                              or not _js(t).strip() or len(_js(t)) > LIMITS["time"]):
                            errs.append(f"{w}: time: a label of 1-{LIMITS['time']} characters, such as \"+40 ms\"")
                        n = f.get("late")
                        if n is not None and not (isinstance(n, int) and not isinstance(n, bool) and 1 <= n <= LIMITS["late"]):
                            errs.append(f"{w}: late: 1-{LIMITS['late']} (how many rows later the message lands)")
                        if n is not None and f.get("drop") is not None:
                            errs.append(f"{w}: a dropped message never lands; leave out late:")
                    messages += 1
        if s.get("run") is not None:
            if not run:
                errs.append(f"{where}: run: needs a terminal scene")
                continue
            if not terms2:
                check_run(where, s["run"], tstate[""])
            elif not _obj(s["run"]):
                errs.append(f"{where} run: {{<terminal id>: {{cmd, out, hl}}}} (this card has two terminals: {', '.join(term_keys)})")
            else:
                for tid, r in s["run"].items():
                    tid = _js(tid)
                    if tid not in term_keys:
                        errs.append(f"{where} run: '{tid}' is not one of the terminals ({', '.join(term_keys)})")
                    else:
                        check_run(f"{where} run {tid}", r, tstate[tid])
    if any(p["type"] == "ladder" for p in ps) and messages > LIMITS["messages"]:
        errs.append(f"{messages} messages (at most {LIMITS['messages']}); split the exchange into two cards")
    if run:
        for k in term_keys:
            t = tstate[k]
            if not t["runs"]:
                errs.append(f"terminal '{k}' needs run: on at least one step" if terms2
                            else "a terminal scene needs run: on at least one step")
            if t["lines"] > LIMITS["termLines"]:
                errs.append(f"{f'terminal {chr(39)}{k}{chr(39)}: ' if terms2 else ''}"
                            f"{t['lines']} terminal lines in all (at most {LIMITS['termLines']})")
    if table:
        for k, tabs in _table_states(spec):
            for name, rows in tabs.items():
                if len(rows) > LIMITS["tableRows"]:
                    errs.append(f"table '{name}': {len(rows)} rows after step {k} (at most {LIMITS['tableRows']})")
                    break
                for r in rows:
                    for c in r:
                        if len("" if c is None else _js(c)) > LIMITS["cell"]:
                            errs.append(f"table '{name}': '{_js(c)}' is over {LIMITS['cell']} characters")
    return list(dict.fromkeys(errs))


def warnings(spec) -> list[str]:
    """Warnings, not errors (as SCENE.warnings): a terminal that doesn't say which real run its output comes
    from, on the scene or on every step's run (user, Dec 19: every scene shows a real run)."""
    if not _obj(spec):
        return []
    raw = spec.get("scene")
    terms = [s for s in (raw if isinstance(raw, list) else [raw]) if _obj(s) and s.get("type") == "terminal"]
    steps = spec.get("simulate") if isinstance(spec.get("simulate"), list) else []
    for term in terms:
        if term.get("from"):
            continue
        runs = [(s["run"].get(_js(term.get("id"))) if len(terms) == 2 else s["run"])
                for s in steps if _obj(s) and _obj(s.get("run"))]
        runs = [r for r in runs if _obj(r)]
        if not (runs and all(r.get("from") for r in runs)):
            return ["a terminal scene with no from: (say which real run its output comes from)"]
    return []


def card_errors(sb: dict) -> list[str]:
    """For core.show_block_errors: the scene checks, then the tables (columns, row widths) as on any
    step card, each with the card's title."""
    title = sb.get("title") or "(untitled)"
    errs = [] if sb.get("title") else ["show block needs a title"]
    errs += [f"show '{title}': {e}" for e in scene_card_errors(sb)]
    tables = sb.get("tables") or {}
    if not _obj(tables):
        return errs + [f"show '{title}': tables must map a table title to columns and rows"]
    width = {}
    for name, t in tables.items():
        cols = t.get("columns") if _obj(t) else None
        if not isinstance(cols, list) or not cols:
            errs.append(f"show '{title}' table '{name}': needs columns")
            continue
        width[name] = len(cols)
        for r in t.get("rows") or []:
            if not isinstance(r, list) or len(r) != len(cols):
                errs.append(f"show '{title}' table '{name}': row {r} needs {len(cols)} cells")
    for j, st in enumerate(sb.get("simulate") or [], 1):
        for name, ch in ((st or {}).get("tables") or {}).items() if _obj(st) and _obj(st.get("tables")) else []:
            if name not in width:
                errs.append(f"show '{title}' step {j}: table '{name}' is not in tables")
                continue
            if not _obj(ch) or set(ch) - {"set", "del"}:
                errs.append(f"show '{title}' step {j}: table '{name}' takes set and del")
                continue
            for r in ch.get("set") or []:
                if not isinstance(r, list) or len(r) != width[name]:
                    errs.append(f"show '{title}' step {j}: table '{name}': row {r} needs {width[name]} cells")
    return errs
