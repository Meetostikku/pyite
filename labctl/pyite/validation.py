"""Validation: moved out of core.py as is (cleanup step 4, Dec 2026). core re-exports every name here,
so `core.<name>` keeps working; names tests patch on core are read as `core.<name>`."""
from __future__ import annotations

import difflib
import re
import subprocess
from pathlib import Path
import yaml
from . import protocols

from . import core, priv
from .vblocks import workbook_of
from .core import (CHECK_WAIT_MAX, DUPLICATES, LEVELS, Lab, SERIES_NEXT, TASK_DIR, VIEW_TYPES, _FAST, _load_yaml, _raw_topology_keys, kinds)


def validate_video(lab: Lab) -> list[str]:
    """`video:` (a big lab's narrated video, the viewer's ?video=1): `chapters`, each `{flows: [ids], title?}`,
    one video per chapter (record-lab.mjs --viewer --part N), its flows played in order."""
    v = lab.data.get("video")
    if v is None:
        return []
    if not isinstance(v, dict) or set(v) - {"chapters"} or not isinstance(v.get("chapters"), list) or not v["chapters"]:
        return ["video: takes `chapters:`, a list of {flows: [flow ids], title}"]
    ids = {f.get("id"): f for f in lab.data.get("flows") or [] if isinstance(f, dict)}
    errs = []
    for i, c in enumerate(v["chapters"], 1):
        if not isinstance(c, dict) or set(c) - {"flows", "title"} or not isinstance(c.get("flows"), list) or not c["flows"]:
            errs.append(f"video chapter {i}: takes flows (a list of flow ids) and an optional title")
            continue
        for fid in c["flows"]:
            f = ids.get(fid)
            if not f:
                errs.append(f"video chapter {i}: no flow '{fid}'")
                continue
            silent = [str(k) for k, h in enumerate(f.get("hops") or [], 1) if not (h or {}).get("say")]
            if silent:
                errs.append(f"video chapter {i}: flow '{fid}' hop(s) {', '.join(silent)} have no say: (the video narrates every hop)")
            if not (f.get("about") or {}).get("watching") or not (f.get("about") or {}).get("watch_for"):
                errs.append(f"video chapter {i}: flow '{fid}' needs about.watching and about.watch_for (its first and last cards)")
    return errs


def version_block_errors(lab: Lab) -> list[str]:
    """One README for a lab and its FRR version (vblocks.py, cleanup step 5): the blocks in a lab's own README follow
    the rules, and an FRR version whose base README carries blocks has no README of its own beside it."""
    from . import vblocks
    own = lab.path / "README.md"
    errs = vblocks.lint(own.read_text()) if own.is_file() else []
    if own.is_file() and lab.data.get("variant") and lab.data.get("_readme_from"):
        base = Path(lab.data["_readme_from"]) / "README.md"
        if base.is_file() and vblocks.has_blocks(base.read_text()):
            errs.append(f"README.md: this FRR version's workbook is the version blocks in {lab.data['variant_of']}'s "
                        "README; remove this copy (scripts/dev/merge-twins.py)")
    return errs


def validate(lab: Lab) -> list[str]:
    errs = []
    d = lab.data
    known = kinds()
    for key in ("title", "module", "objectives"):
        if key not in d:
            errs.append(f"missing '{key}'")
    if d.get("level") and d["level"] not in LEVELS:
        errs.append(f"level must be one of {LEVELS}")
    if d.get("after") and not (core.find_module(str(d["after"])) or (core.LABS_DIR / str(d["after"]) / "module.yaml").is_file()):
        errs.append(f"module.yaml: after '{d['after']}' is not a course module (labs/<name>)")
    if "_layout" in d:   # course tree (ADR-0013): id, module and order come from the folders
        errs += d["_layout"]
        for name in [lab.id, *(d.get("aliases") or [])]:
            if name in DUPLICATES:
                errs.append(f"'{name}' is claimed by more than one lab: {', '.join(str(p) for p in DUPLICATES[name])}")
    else:
        want = f"{lab.series['id']}-{lab.path.name}" if lab.series else lab.path.name
        if lab.id != want:
            errs.append(f"id '{lab.id}' must be '{want}' (from its directory name)")
        if lab.series and lab.series["id"] != lab.series["path"].name:
            errs.append(f"series id '{lab.series['id']}' must match directory name '{lab.series['path'].name}'")
    if lab.series and lab.series.get("next") not in SERIES_NEXT:
        errs.append(f"series.yaml next: '{lab.series.get('next')}' must be one of {', '.join(SERIES_NEXT)}")
    errs += version_block_errors(lab)
    from . import lite   # lite browser copies: the parent, the subset rule, browser blocks, vm-only reasons
    errs += lite.errors(lab)
    if lab.reading:
        return errs + validate_reading(lab)
    from . import traffic   # crafted flows (ADR-0015): caps and fields
    errs += traffic.validate(lab)
    errs += troubleshooting_lint(lab)
    # the viewer's views for this lab, beside the hop path (user, 2026-12-06): `timeline: tcp` keeps whole
    # TCP connections for the ladder, `timeline: arp` (or another protocol with a ladder, labctl/pyite/decoders/) draws that protocol's
    # exchanges from the control-plane ring (D-ladder, Dec 8); control and meters are planned
    for v in d.get("views") or []:
        kind = next(iter(v)) if isinstance(v, dict) and len(v) == 1 else v if isinstance(v, str) else None
        if kind not in VIEW_TYPES:
            errs.append(f"views: unknown view {v!r} (use {', '.join(sorted(VIEW_TYPES))})")
        elif kind == "timeline" and isinstance(v, dict):
            # `tcp` is the TCP ladder (conversations.py); the others are exchange ladders (exchanges.py)
            from . import decoders   # every protocol whose descriptor has a ladder
            ok = ("tcp", *decoders.ladders())
            w = v[kind]
            for p in (w if isinstance(w, list) else [w]):
                if p not in ok and p is not None:
                    errs.append(f"views: timeline takes {', '.join(ok)} (or a list of them), not {p!r}")
            if isinstance(w, list) and "tcp" in w and len(w) > 1:
                errs.append("views: timeline: tcp is a ladder of its own; list it alone")
            if w not in ("tcp", None) and core.is_troubleshooting(lab):
                errs.append("views: a troubleshooting lab gets no exchange ladder (it would show the fault)")
        elif kind == "streams":
            # syslog and IPFIX/NetFlow counters and charts (streams.py), a tab beside any exchange ladder
            from . import decoders
            ok = list(decoders.streams())
            w = v[kind] if isinstance(v, dict) else None
            ps = w if isinstance(w, list) else [w]
            for p in ps:
                if p not in ok:
                    errs.append(f"views: streams takes {', '.join(ok)} (or a list of them), not {p!r}")
            from . import history
            if history.tcp_timeline(lab) or "runs" in history.view_kinds(lab):
                errs.append("views: streams shares the Experiments tab with exchange ladders only, "
                            "not with timeline: tcp or runs")
    # the node window's focus views (#2783): view names from images.yaml, shown first on every node that has them
    nv = d.get("node_views")
    if nv is not None:
        from . import nodeviews
        names = nodeviews.known_views()
        if not isinstance(nv, list) or not nv or not all(isinstance(v, str) for v in nv):
            errs.append("node_views: a list of view names, e.g. [OSPF, BFD]")
        else:
            for v in nv:
                if v not in names:
                    near = difflib.get_close_matches(v, names, n=1)
                    errs.append(f"node_views: unknown view {v!r}" + (f" (did you mean {near[0]!r}?)" if near else "")
                                + "; the names are the views in images.yaml")
            if len(set(nv)) != len(nv):
                errs.append("node_views: a view is listed twice")
    errs += layers_errors(d.get("layers"))
    from . import tabs   # provider tabs (ADR-0020): `views: - tabs: [cloud-path, …]`
    errs += tabs.validate(lab)
    errs += validate_video(lab)
    from . import conditions   # the network conditions panel (opt-in): its links and run command
    errs += conditions.validate(lab)
    from . import levers   # the Runs tab's levers and measured runs (opt-in): commands, ranges, classes
    errs += levers.validate(lab)
    from . import webproxy   # the lab's web pages (`web:`): declared nodes and ports, workbook web: links
    errs += webproxy.validate(lab)
    from . import names   # `names: off` (#865)
    errs += names.validate(lab)
    from . import radios   # simulated Wi-Fi radios (`radios:`, `radio_init:`; ADR-0018)
    errs += radios.errors(lab.nodes)
    for n, spec in lab.nodes.items():
        ri = spec.get("radio_init")
        if ri and ("/" in str(ri) or not (lab.cfg_dir / str(ri)).is_file()):
            errs.append(f"node {n}: radio_init must be a file in configs/ (configs/{ri} not found)")
    if d.get("type", "lab") != "lab":
        errs.append(f"type must be 'lab' or 'reading', not '{d.get('type')}'")
    if not lab.nodes:
        errs.append("topology has no nodes")
    curriculum = core.LABS_DIR in lab.path.parents   # packs and labs elsewhere may still keep a lab.yaml topology
    if curriculum and "topology" in _raw_topology_keys(lab):
        errs.append(f"the topology lives in the lab's .clab.yml, not in {'series' if lab.series else 'lab'}.yaml "
                    f"(ADR-0016; move it with: labctl clab {lab.id} --migrate)")
    elif curriculum and not lab.clab_source and lab.nodes:
        errs.append("no <id>.clab.yml next to lab.yaml (a series: next to series.yaml)")
    elif curriculum and lab.nodes and (not lab.series or lab.series["step"] == 1):   # a series' file once, on its first lab
        from . import clabsrc
        stale = clabsrc.drift(lab)
        if stale:
            errs.append(f"{lab.clab_source.name} isn't what labctl writes for this lab ({stale[0]}"
                        f"{f'; {len(stale) - 1} more' if len(stale) > 1 else ''}): write it again with "
                        f"labctl clab {lab.id} --write")
    for name, spec in lab.nodes.items():
        if spec["kind"] not in known:
            errs.append(f"node {name}: unknown kind '{spec['kind']}' (known: {', '.join(known)})")
        cfg = spec.get("config")
        if cfg and not (lab.cfg_dir / cfg).exists():
            errs.append(f"node {name}: config file configs/{cfg} not found")
        init = spec.get("init")
        if init and spec["kind"] == "host":
            errs.append(f"node {name}: init is for non-host nodes; a host's config is already its init script")
        elif init and ("/" in str(init) or str(init).startswith(".")):
            errs.append(f"node {name}: init must be a file name in configs/, not a path")
        elif init and not (lab.cfg_dir / init).exists():
            errs.append(f"node {name}: init script configs/{init} not found")
        if "role" in spec and (spec["role"] != "tester" or spec["kind"] != "host"):
            errs.append(f"node {name}: role can only be 'tester', on a host node")
    for where, v in [("daemons", d.get("daemons")), *((f"node {n}: daemons", s.get("daemons")) for n, s in lab.nodes.items())]:
        if v is not None and v not in ("all", "auto") and not (isinstance(v, list) and set(v) <= set(frr_daemon_names())):
            errs.append(f"{where} must be all, auto or a list of {', '.join(frr_daemon_names())} (#61, #347)")
    used = set()
    for l in lab.links:
        for n, i in ((l.a, l.a_if), (l.b, l.b_if)):
            if n not in lab.nodes:
                errs.append(f"link {l.id}: unknown node '{n}'")
            if (n, i) in used:
                errs.append(f"link {l.id}: interface {n}:{i} used twice")
            used.add((n, i))
    defense_tests = {t.get("name") for t in d.get("tests") or [] if t.get("defense_test")}
    for i, c in enumerate(d.get("checks") or []):
        if c.get("node") not in lab.nodes:
            errs.append(f"check #{i+1} '{c.get('name')}': unknown node '{c.get('node')}'")
        if not any(k in c for k in ("contains", "not_contains", "regex", "jq")):
            errs.append(f"check #{i+1} '{c.get('name')}': needs contains/not_contains/regex/jq")
        rx = str(c.get("regex") or "")
        if "(?!" in rx and re.match(r"(\(\?\w+\))?\^\(\?", rx):
            # checks match with re.M, so ^ also matches at every line start: "X present, Y absent" then
            # passes from any line after Y (Gitea #26). Anchor whole-output lookaheads with \A.
            errs.append(f"check #{i+1} '{c.get('name')}': regex starts with ^ and has a negative lookahead; "
                        "use \\A (checks match line by line, so ^ lets it pass from any line after the bad one)")
        if "defense_test" in c and c["defense_test"] not in defense_tests:
            errs.append(f"check #{i+1} '{c.get('name')}': defense_test '{c['defense_test']}' is not a test with "
                        "defense_test: true")
        if "pause" in c and not (isinstance(c["pause"], (int, float)) and 0 <= c["pause"] <= 30):
            errs.append(f"check #{i+1} '{c.get('name')}': pause is 0 to 30 seconds")
        if "wait" in c and not (isinstance(c["wait"], (int, float)) and not isinstance(c["wait"], bool)
                                and 0 <= c["wait"] <= CHECK_WAIT_MAX):
            errs.append(f"check #{i+1} '{c.get('name')}': wait is 0 to {CHECK_WAIT_MAX} seconds")
    for i, t in enumerate(d.get("tests") or []):
        if t.get("node") not in lab.nodes or not t.get("cmd") or not t.get("name"):
            errs.append(f"test #{i+1}: needs name, cmd and a valid node")
        elif t.get("defense_test") and lab.nodes[t["node"]].get("role") != "tester":
            errs.append(f"test #{i+1} '{t['name']}': a defense test runs on a node with role: tester")
        rec = t.get("record")
        if rec is not None and not re.fullmatch(r"\d+\s*[sm]?", str(rec)):
            errs.append(f"test #{i+1}: record must be a duration like 90s or 2m (ICD §8.7)")
        elif rec is not None and int(re.match(r"\d+", str(rec)).group()) * (60 if str(rec).strip().endswith("m") else 1) > 600:
            errs.append(f"test #{i+1}: record is at most 10m (ICD §8.7)")
    sol = lab.path / "solution"
    if sol.is_dir():
        flat = [f for f in sol.iterdir() if f.is_file() and not f.name.startswith(".")]
        tasks = core.solution_tasks(lab)
        if flat and tasks:
            errs.append("solution/: use per-node files or task<N>/ folders, not both")
        for d in (x for x in sol.iterdir() if x.is_dir() and not TASK_DIR.fullmatch(x.name)):
            errs.append(f"solution/{d.name}/: folders must be named task1, task2, …")
        readme_tasks = {int(n) for n in re.findall(r"\*\*Task (\d+)\.\*\*", workbook_of(lab) or "")}
        for n, files in tasks.items():
            if n not in readme_tasks:
                errs.append(f"solution/task{n}/: the workbook has no **Task {n}.**")
        for f in flat + [f for files in tasks.values() for f in files]:
            if f.stem not in lab.nodes:
                errs.append(f"solution/{f.relative_to(sol)}: no node named '{f.stem}'")
    for kind in ("checks", "tests"):
        for c in d.get(kind) or []:
            if "ecmp" in c and not isinstance(c["ecmp"], bool):
                errs.append(f"{kind[:-1]} '{c.get('name')}': ecmp must be true or false (ICD §8.6)")
            mark = {_norm(str(c.get("cmd", "")))} if c.get("ecmp") is True else frozenset()
            errs += [f"{kind[:-1]} '{c.get('name')}': {e}" for e in traffic_errors(str(c.get("cmd", "")), max_secs=10, ecmp=mark)]
    errs += validate_workbook(lab)
    if SUMMARY_IS_ERROR:
        errs += core.summary_lint(lab)
    if INTRO_IS_ERROR:
        errs += core.intro_lint(lab)
    if core.GLOSS_FIRST_USE_IS_ERROR:   # ICD §1.2, once every lab passed it as a warning
        errs += glossary_first_use(lab)
    return errs


# Traffic budget (docs/WORKBOOK_ICD.md §8.6): labs are a learning environment on a shared VM, so every
# generator is capped. Use the least traffic that makes the mechanism visible.
MAX_RATE_BPS = 20e6      # per iperf stream


MAX_STREAMS = 4


# ECMP and aliasing demonstrations (ICD §8.6, Gitea #247): a test or check marked `ecmp: true`, and README
# blocks that run its very command, may use up to 8 streams, 40M in all. Linux hashes each TCP socket to a
# next hop at random, so with 4 flows all of them take one path in 1 run of 8; with 8 flows, 1 in 128.
MAX_ECMP_STREAMS = 8


MAX_ECMP_TOTAL_BPS = 40e6


MIN_PING_INTERVAL = 0.05  # 20 packets/s


_UNITS = {"": 1, "k": 1e3, "m": 1e6, "g": 1e9}


def _rate(v: str) -> float | None:
    m = re.fullmatch(r"([\d.]+)([kKmMgG]?)(?:/\d+)?", v)
    return float(m.group(1)) * _UNITS[m.group(2).lower()] if m else None


def _opt(argv: list[str], *names: str) -> str | None:
    for i, a in enumerate(argv):
        for n in names:
            if a == n and i + 1 < len(argv):
                return argv[i + 1]
            if n.startswith("--") and a.startswith(n + "="):
                return a.split("=", 1)[1]
            if not n.startswith("--") and a.startswith(n) and len(a) > len(n):
                return a[len(n):]
    return None


def _norm(cmd: str) -> str:
    return " ".join(cmd.split())


def ecmp_cmds(lab) -> set[str]:
    """Commands of the lab's tests and checks marked `ecmp: true` (an ECMP or aliasing demonstration)."""
    return {_norm(str(c.get("cmd", ""))) for k in ("checks", "tests") for c in lab.data.get(k) or []
            if isinstance(c, dict) and c.get("ecmp") is True}


def traffic_errors(cmd: str, max_secs: int = 60, ecmp: set[str] | frozenset = frozenset()) -> list[str]:
    """Flag traffic generators in a shell command line that exceed the traffic budget. `ecmp`: commands
    (as _norm writes them) of tests and checks marked `ecmp: true`, which may run up to 8 iperf streams."""
    errs = []
    for seg in re.split(r"[;&|\n]+|\$\(|`", cmd):
        argv = seg.replace("'", " ").replace('"', " ").split()
        while argv and (argv[0] in ("sudo", "timeout", "exec") or re.fullmatch(r"[\d.]+[smh]?", argv[0])):
            argv = argv[1:]
        if not argv:
            continue
        prog = argv[0].rsplit("/", 1)[-1]
        if prog in ("iperf", "iperf3") and _opt(argv, "-c", "--client") is not None:
            b = _opt(argv, "-b", "--bitrate", "--bandwidth")
            r = _rate(b) if b else None
            if b is None:
                errs.append(f"`{seg.strip()}`: iperf client needs an explicit -b rate (<= 20M)")
            elif r is None or r == 0 or r > MAX_RATE_BPS:
                errs.append(f"`{seg.strip()}`: -b {b} exceeds the 20M per-stream budget (0 means unlimited)")
            par = _opt(argv, "-P", "--parallel")
            demo = _norm(seg) in ecmp
            if par and par.isdigit() and int(par) > (MAX_ECMP_STREAMS if demo else MAX_STREAMS):
                errs.append(f"`{seg.strip()}`: -P {par} exceeds {MAX_ECMP_STREAMS if demo else MAX_STREAMS} streams"
                            + ("" if demo else f" ({MAX_ECMP_STREAMS} only in a test or check marked `ecmp: true`, ICD §8.6)"))
            elif demo and par and par.isdigit() and int(par) > MAX_STREAMS and r and r * int(par) > MAX_ECMP_TOTAL_BPS:
                errs.append(f"`{seg.strip()}`: {par} streams of {b} exceed 40M in all (ICD §8.6)")
            t = _opt(argv, "-t", "--time")
            if t and re.fullmatch(r"[\d.]+", t) and (float(t) == 0 or float(t) > max_secs):
                errs.append(f"`{seg.strip()}`: -t {t} exceeds {max_secs}s here")
        elif prog in ("ping", "ping6"):
            if "-f" in argv or any(re.fullmatch(r"-[a-zA-Z]*f[a-zA-Z]*", a) and not a.startswith("-I") for a in argv[1:]):
                errs.append(f"`{seg.strip()}`: flood ping (-f) is not allowed")
            i = _opt(argv, "-i")
            if i and re.fullmatch(r"[\d.]+", i) and float(i) < MIN_PING_INTERVAL:
                errs.append(f"`{seg.strip()}`: ping -i {i} is faster than 20 packets/s")
        elif prog == "hping3" and any(a in ("--flood", "--faster") for a in argv):
            errs.append(f"`{seg.strip()}`: hping3 flood modes are not allowed")
        elif prog == "nf-traffic" and len(argv) > 1 and argv[1] in ("iperf", "udp"):
            rate = argv[3] if argv[1] == "iperf" and len(argv) > 3 else argv[4] if argv[1] == "udp" and len(argv) > 4 else None
            r = _rate(rate) if rate else None
            if rate and (r is None or r > MAX_RATE_BPS):
                errs.append(f"`{seg.strip()}`: nf-traffic rate {rate} exceeds the 20M budget")
    return errs


# diagram types workbooks may use (ICD §6.3); others render but haven't been checked in the Workbook panel
MERMAID_TYPES = ("sequenceDiagram", "stateDiagram-v2", "flowchart", "block-beta", "packet-beta")


FENCE_RE = re.compile(r"^```([^\n`]*)\n(.*?)^```\s*$", re.M | re.S)


class _BlockLoader(yaml.SafeLoader):
    """Workbook blocks (show, figure, quiz, vendors, play) as strictly as the UI reads them (#689): the
    Workbook parses them with js-yaml, which refuses a block with the same key twice in one mapping, where
    PyYAML would silently keep the last one and labctl validate would pass a card the UI can't draw."""


def _no_duplicate_keys(loader, node):
    seen = {}
    for k, _ in node.value:       # before merge keys (<<) are expanded: overriding a merged key is fine
        if not isinstance(k, yaml.ScalarNode) or k.tag == "tag:yaml.org,2002:merge":
            continue
        key = loader.construct_object(k)
        if key in seen:
            raise yaml.constructor.ConstructorError(
                "while reading a mapping", node.start_mark,
                f"duplicated mapping key '{key}' (first at line {seen[key] + 1} of the block)", k.start_mark)
        seen[key] = k.start_mark.line
    return loader.construct_mapping(node, deep=True)


_BlockLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _no_duplicate_keys)


def load_block(body: str):
    """One workbook block's YAML, read as the Workbook reads it (duplicate keys are an error)."""
    return yaml.load(body, Loader=_BlockLoader)


def _line_of(text: str, offset: int) -> int:
    """The 1-based line number of a character offset (a block's ``` fence)."""
    return text.count("\n", 0, offset) + 1


# keys whose values are prose: an unquoted one with ': ' in it (as after an IPv6 '::') breaks YAML
_PROSE_KEYS = ("title", "caption", "note", "about", "simplifies", "label", "question", "text", "why", "at", "value")


def yaml_block_error(e: Exception, body: str, line0: int | None = None) -> str:
    """'not valid YAML' for a ```show / ```figure block, with where (Q67): the README.md line of the
    problem and of the block's fence, the offending line, and a hint when it is an unquoted title or
    caption whose text has a ': ' in it (IPv6 '2001:db8:: is' reads as a key)."""
    mark = getattr(e, "problem_mark", None)
    msg = getattr(e, "problem", None) or str(e).splitlines()[0]
    lines = body.splitlines()
    if mark is None or mark.line >= len(lines):
        return f"not valid YAML: {msg}" + (f" (README.md, block at line {line0})" if line0 else "")
    bad = lines[mark.line]
    where = (f"README.md line {line0 + 1 + mark.line}, in the block at line {line0}" if line0
             else f"line {mark.line + 1} of the block")
    out = f"not valid YAML at {where}: {msg}: `{bad.strip()}`"
    # the key whose unquoted value holds the ': ' YAML stopped at
    keys = [k for k in re.findall(r"(?:^|[{,\-]\s*)(\w+)\s*:\s", bad[:mark.column + 1]) if k in _PROSE_KEYS]
    if keys and "mapping values" in msg:
        k = keys[-1]
        why = "an IPv6 address's '::' followed by a space" if "::" in bad else "a ': '"
        out += f". Hint: quote the {k} ({k}: \"…\"): {why} reads as a new YAML key"
    return out


# an unquoted prose value with ' #' in it: YAML reads the rest as a comment, so the card shows half a sentence (#850)
_HASH_CUT_RE = re.compile(r"^\s*(?:-\s+)?(" + "|".join(_PROSE_KEYS) + r"):[ \t]+(?![\"'\[{|>&*!])[^\n]*?[ \t]#"
                          r"|[{,]\s*(" + "|".join(_PROSE_KEYS) + r"):[ \t]+(?![\"'\[{|>&*!])[^,}\n]*?[ \t]#")


def hash_cut_lint(text: str) -> list[str]:
    """```show and ```figure values cut at ' #' (#850): `caption: reads #!/bin/bash` is the caption
    "reads", the rest a YAML comment. Quote such a value."""
    errs = []
    for fm in FENCE_RE.finditer(text):
        if (fm.group(1).split()[:1] or [""])[0] not in ("show", "figure"):
            continue
        line0 = _line_of(text, fm.start())
        for i, line in enumerate(fm.group(2).splitlines(), 1):
            m = _HASH_CUT_RE.search(line)
            if m:
                k = m.group(1) or m.group(2)
                errs.append(f"README.md line {line0 + i}: the unquoted {k} has ' #' in it, so YAML cuts it there "
                            f"and reads the rest as a comment: `{line.strip()[:80]}`. Quote the {k} ({k}: \"…\") (ICD §6.1)")
    return errs


PIN_RE = re.compile(r"(?:^|\s)(?:on:|cli\s+)([A-Za-z0-9_-]+)")


# fences the Workbook renders without a paste button (labctl/ui/app.js NO_PASTE, plus drawn blocks)
NO_PASTE = {"show", "console", "text", "yaml", "yml", "json", "plain", "output", "mermaid", "figure", "vendors", "play"}


VENDOR_KEYS = {"ios-xe", "ios", "ios-xr", "junos", "sros", "eos"}          # ICD §5.4


PLAY_KEYS = {"say", "focus", "view", "zoom", "mark", "card", "capture", "show", "run", "highlight", "test", "solve", "link", "until", "check", "wait",
             "type_at", "label", "think"}  # ICD §6.5


PLAY_VIEWS = ("topology", "terminal", "checks", "capture", "card")


SIM_TONES = ("ok", "info", "warn", "bad", "muted")


SIM_LINK_STATES = ("up", "down", "blocked", "none")   # none: not drawn yet


SIM_FRAME_KEYS = {"path", "from", "to", "label", "color", "at", "speed", "drop", "pdu", "new", "tag", "bad"}


SIM_TIMED_KEYS = SIM_FRAME_KEYS | {"every", "count"}


SIM_STEP_KEYS = {"caption", "send", "ports", "links", "tables"}


SIM_MAX_STEPS = 12


# protocol fields on frames (ICD §6.1 "Protocol fields"); labctl/ui/pdu.js PDU.LIMITS
PDU_LIMITS = {"fields": 12, "key": 16, "value": 40, "proto": 32, "tag": 4}


PDU_KEY_RE = re.compile(r"(?:^|[\s{,])pdu\s*:", re.M)


STAGE_KINDS = ("router", "switch", "host",   # + icon kinds, drawn as tiles (stage.js ICONS; same list)
               "phone", "rotary", "operator", "switchboard", "exchange", "pbx", "gateway", "server", "cloud", "mux")


STAGE_LIMITS = {"nodes": 16, "links": 24, "coord": 1000, "gap": 36, "label": 24, "link_label": 12}


STAGE_ID_RE = re.compile(r"^[A-Za-z0-9_.]+(?:-[A-Za-z0-9_.]+)*$")


STAGE_ICON_KINDS = STAGE_KINDS[3:]


STAGE_PATH_RE = re.compile(r"^[Mm][MmLlHhVvCcSsQqTtAaZz0-9.,\s-]*$")


STAGE_ICON_PATH_MAX = 2000


def stage_icon_ok(v) -> bool:
    """A node's `icon:` (as stage.js iconOf): a built-in icon name, SVG path data on the 24 x 24 grid,
    or one or two symbol characters (an emoji)."""
    t = str(v).strip()
    if t in STAGE_ICON_KINDS:
        return True
    if STAGE_PATH_RE.match(t) and len(t) <= STAGE_ICON_PATH_MAX:
        return True
    return 1 <= len(t) <= 2 and not re.search(r"[A-Za-z0-9<>&\"']", t)


def _num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def stage_graph(stage) -> tuple[list[str], set, dict, set]:
    """Read a show card's `stage:` (ICD §6.1 "Stages"), as labctl/ui/stage.js STAGE.parse does.
    Returns (errors, nodes, adjacency, link ends). A link end is "<node>:<peer>", or
    "<node>:<interface>" when the link names its interfaces (a_if, b_if): one name per end."""
    errs, nodes, adj, ends = [], {}, {}, {}
    if not isinstance(stage, dict):
        return ["stage must be a mapping with nodes and links"], set(), {}, set()
    if set(stage) - {"nodes", "links"}:
        errs.append(f"stage: unknown key(s) {', '.join(sorted(map(str, set(stage) - {'nodes', 'links'})))}")
    raw = stage.get("nodes")
    if not isinstance(raw, dict) or not raw:
        return errs + ["stage: nodes must map each node name to [x, y] or {at: [x, y], label, kind}"], set(), {}, set()
    for nid, v in raw.items():
        nid = str(nid)
        at = v if isinstance(v, list) else v.get("at") if isinstance(v, dict) else None
        if not STAGE_ID_RE.match(nid):
            errs.append(f"stage node '{nid}': use letters, digits, '_', '.' and single '-'")
        if not (isinstance(at, list) and len(at) == 2 and all(_num(c) for c in at)):
            errs.append(f"stage node '{nid}': needs a position [x, y]")
            at = [0, 0]
        elif any(c < 0 or c > STAGE_LIMITS["coord"] for c in at):
            errs.append(f"stage node '{nid}': position {at} is outside 0-{STAGE_LIMITS['coord']}")
        if isinstance(v, dict):
            if set(v) - {"at", "label", "kind", "icon"}:
                errs.append(f"stage node '{nid}': unknown key(s) {', '.join(sorted(map(str, set(v) - {'at', 'label', 'kind', 'icon'})))}")
            if v.get("icon") is not None and not stage_icon_ok(v["icon"]):
                errs.append(f"stage node '{nid}': icon must be one of {', '.join(STAGE_ICON_KINDS)}, SVG path data on a "
                            f"24 x 24 grid (starting with M, at most {STAGE_ICON_PATH_MAX} characters), or one or two symbol characters")
            if v.get("kind") is not None and v.get("kind") not in STAGE_KINDS:
                errs.append(f"stage node '{nid}': kind '{v.get('kind')}' is not one of {', '.join(STAGE_KINDS)}")
            if len(str(v.get("label") or "")) > STAGE_LIMITS["label"]:
                errs.append(f"stage node '{nid}': label is over {STAGE_LIMITS['label']} characters")
        nodes[nid] = at
        adj[nid] = set()
    if len(nodes) > STAGE_LIMITS["nodes"]:
        errs.append(f"stage: {len(nodes)} nodes (at most {STAGE_LIMITS['nodes']}); split the idea into two cards")
    names = list(nodes)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            if ((nodes[a][0] - nodes[b][0]) ** 2 + (nodes[a][1] - nodes[b][1]) ** 2) ** 0.5 < STAGE_LIMITS["gap"]:
                errs.append(f"stage: nodes '{a}' and '{b}' are closer than {STAGE_LIMITS['gap']}")

    def split(pair):
        parts = str(pair).split("-")
        for i in range(1, len(parts)):
            a, b = "-".join(parts[:i]), "-".join(parts[i:])
            if a in nodes and b in nodes:
                return a, b
        return None, None

    raw_links = stage.get("links") or []
    if not isinstance(raw_links, list):
        errs.append("stage: links must be a list")
        raw_links = []
    pairs, n_links = set(), 0
    for i, v in enumerate(raw_links):
        where = f"stage link {i + 1}"
        a = b = label = a_if = b_if = None
        if isinstance(v, str):
            a, b = split(v)
        elif isinstance(v, dict) and "a" in v:
            a, b, label, a_if, b_if = (v.get(k) for k in ("a", "b", "label", "a_if", "b_if"))
            if set(v) - {"a", "b", "label", "a_if", "b_if"}:
                errs.append(f"{where}: unknown key(s) {', '.join(sorted(map(str, set(v) - {'a', 'b', 'label', 'a_if', 'b_if'})))}")
        elif isinstance(v, dict) and len(v) == 1:
            (k, label), = v.items()
            a, b = split(k)
        if not a or not b:
            errs.append(f"{where}: {v!r} is not \"a-b\" between two stage nodes")
            continue
        a, b = str(a), str(b)
        if a not in nodes or b not in nodes:
            errs.append(f"{where}: unknown node(s) {', '.join(x for x in (a, b) if x not in nodes)}")
            continue
        if a == b:
            errs.append(f"{where}: a link needs two different nodes")
            continue
        if frozenset((a, b)) in pairs:
            errs.append(f"{where}: {a} and {b} are already linked (one link per pair)")
            continue
        pairs.add(frozenset((a, b)))
        n_links += 1
        if label is not None and len(str(label)) > STAGE_LIMITS["link_label"]:
            errs.append(f"{where}: label '{label}' is over {STAGE_LIMITS['link_label']} characters")
        adj[a].add(b)
        adj[b].add(a)
        for node, other, ifn in ((a, b, a_if), (b, a, b_if)):
            end = f"{node}:{ifn}" if ifn is not None else f"{node}:{other}"   # one name per end
            if end in ends and ends[end] != frozenset((a, b)):
                errs.append(f"{where}: end '{end}' already names another link")
            ends[end] = frozenset((a, b))
    if n_links > STAGE_LIMITS["links"]:
        errs.append(f"stage: {n_links} links (at most {STAGE_LIMITS['links']})")
    return errs, set(nodes), adj, set(ends)


def stage_card_errors(sb: dict) -> list[str]:
    """A show card with a `stage:` (ICD §6.1 "Stages"): its stage, the rules only stage cards have,
    and the usual show checks against the stage's own nodes, links and ends."""
    title = sb.get("title") or "(untitled)"
    serrs, nodes, adj, ends = stage_graph(sb.get("stage"))
    errs = [f"show '{title}': {e}" for e in serrs]
    if sb.get("live"):
        errs.append(f"show '{title}': a stage card has no live: (there are no real packets to watch on a stage)")
    sim = sb.get("simulate")
    if not isinstance(sim, list) or not any(isinstance(s, dict) and "caption" in s for s in sim):
        errs.append(f"show '{title}': a stage card plays captioned steps (simulate: entries with caption)")
    if not isinstance(sb.get("simplifies"), str) or not sb["simplifies"].strip():
        errs.append(f"show '{title}': a stage card says what it simplifies (simplifies: one sentence)")
    if serrs:
        return errs
    return errs + show_errors({k: v for k, v in sb.items() if k not in ("stage", "simplifies")}, nodes, adj, ends)


def show_block_errors(sb, nodes: set, adj: dict, ends: set, reading: bool = False, radio_ends: frozenset = frozenset()) -> list[str]:
    """One parsed ```show block: an engine card checks its engine's inputs (reading lessons only), a scene
    card its scene (scene.py), a stage card against its own stage, others against the lab."""
    if not isinstance(sb, dict):
        return ["show block must be a YAML mapping"]
    if "engine" in sb:
        from .engines import engine_card_errors   # engines.py imports core
        return engine_card_errors(sb, reading)
    if "scene" in sb:   # a picture that is not a network (ICD §6.1 "Scenes"; ui/scene.js)
        from .scene import card_errors as scene_card_errors
        return scene_card_errors(sb)
    if "stage" in sb:
        return stage_card_errors(sb)
    return show_errors(sb, nodes, adj, ends, radio_ends)


def show_lint(text: str, nodes: set, adj: dict, ends: set, reading: bool = False) -> list[str]:
    """Every ```show block in a README (used for reading lessons, which have no topology)."""
    errs = []
    for fm in FENCE_RE.finditer(text):
        if (fm.group(1).split()[:1] or [""])[0] != "show":
            continue
        try:
            sb = load_block(fm.group(2)) or {}
        except yaml.YAMLError as e:
            errs.append(f"README: show block {yaml_block_error(e, fm.group(2), _line_of(text, fm.start()))} (ICD §6.1)")
            continue
        if not nodes and isinstance(sb, dict) and "stage" not in sb and "engine" not in sb and "scene" not in sb:
            errs.append(f"README: show '{sb.get('title') or '(untitled)'}': a reading lesson has no topology, so a show card needs a stage: or a scene: (ICD §6.1)")
            continue
        errs += [f"README: {e}" for e in show_block_errors(sb, nodes, adj, ends, reading)]
        errs += pdu_lint(sb, text, fm)
    return errs


def _pdu_text(v) -> str:
    """A field value as the card shows it (pdu.js scalar): lists joined with ", "."""
    return ", ".join(_pdu_text(x) for x in v) if isinstance(v, list) else "" if v is None else str(v)


def pdu_errors(sb) -> list[tuple[int, str]]:
    """ICD §6.1 "Protocol fields": `pdu:` (with `new:` and `tag:`) on simulated frames and timed entries.
    Returns (n, error) pairs; n counts the frames that have a pdu: in the block's order (-1 when the
    error is on a frame without one), so the caller can point at the README line."""
    out = []
    if not isinstance(sb, dict) or not isinstance(sb.get("simulate"), list):
        return out
    title = sb.get("title") or "(untitled)"
    sim = [s for s in sb["simulate"] if isinstance(s, dict)]
    frames = []
    if any("caption" in s for s in sim):
        for j, st in enumerate(sim):
            for k, f in enumerate(st.get("send") or [] if isinstance(st.get("send"), list) else []):
                if isinstance(f, dict):
                    frames.append((f"show '{title}' step {j + 1} frame {k + 1}", f))
    else:
        frames = [(f"show '{title}' step {j + 1}", st) for j, st in enumerate(sim)]
    n = -1
    for where, f in frames:
        if "pdu" not in f:
            out += [(-1, f"{where}: {key}: names fields of a pdu:, and this frame has none") for key in ("new", "tag", "bad") if key in f]
            continue
        n += 1
        p = f["pdu"]
        if not isinstance(p, dict) or not p:
            out.append((n, f"{where}: pdu must be a mapping: {{proto: <protocol and message>, <field>: <value>, ...}}"))
            continue
        proto = p.get("proto")
        if not isinstance(proto, str) or not proto.strip():
            out.append((n, f"{where}: pdu needs proto: the protocol and message, e.g. \"OSPF Hello\""))
        elif len(proto) > PDU_LIMITS["proto"]:
            out.append((n, f"{where}: pdu proto '{proto}' is over {PDU_LIMITS['proto']} characters"))
        fields = {str(k): v for k, v in p.items() if k != "proto"}
        for key in ("new", "tag", "bad"):   # a common slip: written inside pdu: they show as packet fields (#104)
            if key in fields:
                out.append((n, f"{where}: {key}: belongs on the frame, beside pdu:, not inside it"))
        fields = {k: v for k, v in fields.items() if k not in ("new", "tag", "bad")}
        if len(fields) > PDU_LIMITS["fields"]:
            out.append((n, f"{where}: pdu has {len(fields)} fields (at most {PDU_LIMITS['fields']}): keep the key ones"))
        for k, v in fields.items():
            if len(k) > PDU_LIMITS["key"]:
                out.append((n, f"{where}: pdu field name '{k}' is over {PDU_LIMITS['key']} characters"))
            if isinstance(v, dict) or (isinstance(v, list) and any(isinstance(x, (dict, list)) for x in v)):
                out.append((n, f"{where}: pdu field '{k}' must be a value or a list of values"))
            elif isinstance(v, bool) or (isinstance(v, list) and any(isinstance(x, bool) for x in v)):
                out.append((n, f"{where}: pdu field '{k}' reads as true/false in YAML; quote it (\"on\", \"yes\")"))
            elif len(_pdu_text(v)) > PDU_LIMITS["value"]:
                out.append((n, f"{where}: pdu field '{k}' is over {PDU_LIMITS['value']} characters; abbreviate it (the table is compact)"))
        for key in ("new", "tag", "bad"):
            v = f.get(key)
            if v is None:
                continue
            if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
                out.append((n, f"{where}: {key}: must be a list of field names of its pdu"))
                continue
            bad = [x for x in v if x not in fields]
            if bad:
                out.append((n, f"{where}: {key}: {', '.join(bad)} not a field of its pdu ({', '.join(fields) or 'no fields'})"))
            if key == "tag" and len(v) > PDU_LIMITS["tag"]:
                out.append((n, f"{where}: tag: {len(v)} fields (at most {PDU_LIMITS['tag']}): the tag is one line under the dot"))
    return out


def pdu_lint(sb, text: str, fm) -> list[str]:
    """pdu_errors for one ```show fence match, each with the README line of its frame's pdu: key."""
    base = text.count("\n", 0, fm.start(2)) + 1
    hits = [base + fm.group(2).count("\n", 0, m.start() + (m.group(0)[0] in " \t\n{,")) for m in PDU_KEY_RE.finditer(fm.group(2))]
    return [f"README line {hits[n] if 0 <= n < len(hits) else base - 1}: {e}" for n, e in pdu_errors(sb)]


def show_errors(sb: dict, nodes: set, adj: dict, ends: set, radio_ends: frozenset = frozenset()) -> list[str]:
    """Errors in one `show` block (ICD §6.1). `simulate:` is either timed sends or, when its entries
    have a `caption`, steps that also set port chips, link states and table rows."""
    errs = []
    title = sb.get("title") or "(untitled)"
    if not sb.get("title"):
        errs.append("show block needs a title")
    if not sb.get("live") and not sb.get("simulate"):
        errs.append(f"show '{title}' needs live and/or simulate")
    live = sb.get("live")
    if live and live.get("link") not in ends and live.get("link") not in radio_ends:   # a radio: sensor:mon0 (ADR-0018)
        errs.append(f"show '{title}': live.link '{live.get('link')}' is not a link endpoint or a node's radio")
    lf = str((live or {}).get("filter") or "").strip()
    if lf and re.fullmatch(r"[\w.+-]+", lf) and lf != lf.lower() and not protocols.by_name(lf):
        errs.append(f"show '{title}': live.filter '{lf}' is not a capture preset (labctl/ui/protocols.yaml)")
    sim = sb.get("simulate") or []
    if not isinstance(sim, list) or not all(isinstance(st, dict) for st in sim):
        return errs + [f"show '{title}': simulate must be a list of mappings"]

    def frame(where, f, keys):
        out = [f"{where}: unknown key(s) {sorted(set(f) - keys)}"] if set(f) - keys else []
        path = f.get("path") or [f.get("from"), f.get("to")]
        bad = [n for n in path if n not in nodes]
        if bad:
            return out + [f"{where}: unknown node(s) {bad}"]
        return out + [f"{where}: {a} and {b} are not linked" for a, b in zip(path, path[1:]) if b not in adj.get(a, ())]

    def ports(where, d):
        if not isinstance(d, dict):
            return [f"{where}: ports must map '<node>:<interface>' to a chip"]
        out = []
        for end, v in d.items():
            if end not in ends:
                out.append(f"{where}: port '{end}' is not a link endpoint")
            if isinstance(v, dict):
                if not v.get("text") or v.get("tone", "info") not in SIM_TONES:
                    out.append(f"{where}: port '{end}' needs text and a tone from {', '.join(SIM_TONES)}")
            elif v is not None and not isinstance(v, str):
                out.append(f"{where}: port '{end}' must be text, {{text, tone}} or null")
        return out

    def links(where, d):
        if not isinstance(d, dict):
            return [f"{where}: links must map '<node>:<interface>' to a state"]
        return ([f"{where}: link '{e}' is not a link endpoint" for e in d if e not in ends]
                + [f"{where}: link '{e}' is '{v}', not one of {', '.join(SIM_LINK_STATES)}" for e, v in d.items() if v not in SIM_LINK_STATES])

    steps = any("caption" in st for st in sim)
    if not steps:
        for key in ("start", "tables"):
            if key in sb:
                errs.append(f"show '{title}': '{key}' needs captioned steps in simulate")
        for j, st in enumerate(sim):
            errs += frame(f"show '{title}' step {j+1}", st, SIM_TIMED_KEYS)
        return errs

    if not 2 <= len(sim) <= SIM_MAX_STEPS:
        errs.append(f"show '{title}': {len(sim)} steps (2-{SIM_MAX_STEPS})")
    start = sb.get("start") or {}
    if set(start) - {"ports", "links"}:
        errs.append(f"show '{title}' start: unknown key(s) {sorted(set(start) - {'ports', 'links'})}")
    errs += ports(f"show '{title}' start", start.get("ports") or {})
    errs += links(f"show '{title}' start", start.get("links") or {})
    tables = sb.get("tables") or {}
    width = {}
    if not isinstance(tables, dict):
        errs.append(f"show '{title}': tables must map a table title to columns and rows")
        tables = {}
    for name, t in tables.items():
        cols = (t or {}).get("columns") if isinstance(t, dict) else None
        if not isinstance(cols, list) or not cols:
            errs.append(f"show '{title}' table '{name}': needs columns")
            continue
        width[name] = len(cols)
        for r in t.get("rows") or []:
            if not isinstance(r, list) or len(r) != len(cols):
                errs.append(f"show '{title}' table '{name}': row {r} needs {len(cols)} cells")
    for j, st in enumerate(sim):
        where = f"show '{title}' step {j+1}"
        if not isinstance(st.get("caption"), str) or not st["caption"].strip():
            errs.append(f"{where}: every step needs a caption")
        if set(st) - SIM_STEP_KEYS:
            errs.append(f"{where}: unknown key(s) {sorted(set(st) - SIM_STEP_KEYS)} (frames go under send:)")
        for k, f in enumerate(st.get("send") or []):
            errs += frame(f"{where} frame {k+1}", f if isinstance(f, dict) else {}, SIM_FRAME_KEYS)
        errs += ports(where, st.get("ports") or {})
        errs += links(where, st.get("links") or {})
        for name, ch in (st.get("tables") or {}).items():
            if name not in width:
                errs.append(f"{where}: table '{name}' is not in tables")
                continue
            if not isinstance(ch, dict) or set(ch) - {"set", "del"}:
                errs.append(f"{where}: table '{name}' takes set and del")
                continue
            for r in ch.get("set") or []:
                if not isinstance(r, list) or len(r) != width[name]:
                    errs.append(f"{where}: table '{name}': row {r} needs {width[name]} cells")
    return errs


def _vendor_errors(body: str, prev_info: str | None, gap: str) -> list[str]:
    """ICD §5.4: a vendors block follows a command block directly and cites a vendor page per entry."""
    errs = []
    if prev_info is None or gap.strip() or (prev_info.split()[:1] or [""])[0] in NO_PASTE:
        errs.append("vendors block must come directly after a command block (ICD §5.4); "
                    "otherwise the Workbook can't attach its tabs")
    try:
        spec = load_block(body) or {}
    except yaml.YAMLError as e:
        return errs + [f"vendors block is not valid YAML: {str(e).splitlines()[0]}"]
    if not isinstance(spec, dict) or not spec:
        return errs + ["vendors block needs at least one vendor entry"]
    for k, v in spec.items():
        if k not in VENDOR_KEYS:
            errs.append(f"vendors: unknown vendor '{k}' (use {', '.join(sorted(VENDOR_KEYS))})")
        if not isinstance(v, dict) or not str(v.get("cmd") or "").strip():
            errs.append(f"vendors: '{k}' needs a cmd")
            continue
        if not str(v.get("doc") or "").startswith("https://"):
            errs.append(f"vendors: '{k}' needs a doc link (https://) to the vendor page the command came from")
    return errs


def _play_errors(lab: "Lab", body: str, rest: str, ends: set, before: str = "") -> list[str]:
    """ICD §6.5: play steps name real nodes, tasks, tests and links, and 'next' blocks exist."""
    try:
        st = load_block(body) or {}
    except yaml.YAMLError as e:
        return [f"play step is not valid YAML: {str(e).splitlines()[0]}"]
    if not isinstance(st, dict) or not st:
        return ["play step is empty"]
    errs = [f"play: unknown key '{k}' (use {', '.join(sorted(PLAY_KEYS))})" for k in st if k not in PLAY_KEYS]
    focus = st.get("focus") or []
    for n in ([focus] if isinstance(focus, str) else focus):
        if n not in lab.nodes:
            errs.append(f"play: focus node '{n}' is not in the topology")
    if "solve" in st and not (lab.path / "solution" / f"task{st['solve']}").is_dir():
        errs.append(f"play: solve {st['solve']} has no solution/task{st['solve']}/ (ICD §2)")
    if "test" in st and st["test"] not in {t.get("name") for t in lab.data.get("tests") or []}:
        errs.append(f"play: test '{st['test']}' is not a tests: entry in lab.yaml")
    lk = st.get("link")
    if lk is not None and (not isinstance(lk, dict) or lk.get("link") not in ends):
        errs.append(f"play: link must be {{link: <node:iface>, up: true|false}} on an existing link")
    # 'next' means the next matching block before the following play step
    upto = re.split(r"^```play\b", rest, maxsplit=1, flags=re.M)[0]
    infos = [i.strip() for i, _ in FENCE_RE.findall(upto)]
    shows = [b for i, b in FENCE_RE.findall(before + rest) if i.strip().split()[:1] == ["show"]]
    def titled(t):
        for b in shows:
            try:
                d = load_block(b) or {}
            except yaml.YAMLError:
                continue
            if isinstance(d, dict) and d.get("title") == t:
                return b
        return None
    if st.get("show") == "next" and not any(i.split()[:1] == ["show"] for i in infos):
        errs.append("play: show: next, but no show block follows before the next play step")
    elif st.get("show") not in (None, "next") and titled(st["show"]) is None:
        errs.append(f"play: show is 'next' or the title of a show card in this workbook; no card is titled {st['show']!r}")
    if st.get("run") == "next" and not any(PIN_RE.search(" " + i) and (i.split()[:1] or [""])[0] not in NO_PASTE for i in infos):
        errs.append("play: run: next, but no pinned command block follows before the next play step")
    def zoomable(text):   # a figure, a diagram, any other drawn or code block, or a Markdown table
        return any((i.strip().split()[:1] or [""])[0] not in {"show", "quiz", "vendors", "play"} for i, _ in FENCE_RE.findall(text)) or \
            re.search(r"^\|.*\|\s*$", FENCE_RE.sub("", text), re.M)
    if "zoom" in st:
        own = re.split(r"^```play\b.*?^```\s*$", before, flags=re.M | re.S)[-1]   # this step's own stretch of workbook
        prev_play = re.findall(r"^```play\b[^\n]*\n(.*?)^```\s*$", before, flags=re.M | re.S)
        try:
            prev_zoom = (load_block(prev_play[-1]) or {}).get("zoom") if prev_play else None
        except yaml.YAMLError:
            prev_zoom = None
        if st["zoom"] not in ("next", "prev", "same"):
            errs.append("play: zoom is 'next' (the figure, diagram, table or code block below the step), 'prev' (above it)"
                        " or 'same' (the previous play step's)")
        elif st["zoom"] == "same" and not prev_zoom:
            errs.append("play: zoom: same, but the previous play step zooms nothing")
        elif st["zoom"] == "next" and not zoomable(upto):
            errs.append("play: zoom: next, but no figure, diagram, table or code block follows before the next play step")
        elif st["zoom"] == "prev" and not zoomable(own):
            errs.append("play: zoom: prev, but no figure, diagram, table or code block since the last play step")
    if "view" in st and st["view"] not in PLAY_VIEWS:
        errs.append(f"play: view is one of {', '.join(PLAY_VIEWS)}")
    mk = st.get("mark")
    one = lambda x: isinstance(x, (str, int, float)) or (isinstance(x, list) and x and all(isinstance(y, (str, int, float)) for y in x))
    if mk is not None and not (one(mk) if not isinstance(mk, list) else mk and all(x is None or one(x) for x in mk)):
        errs.append("play: mark is a text, or a list with one entry per spoken sentence: a text, a [list] of texts, or ~")
    cd = st.get("card")
    if cd is not None:
        nxt = next((b for i, b in FENCE_RE.findall(upto) if i.strip().split()[:1] == ["show"]), None) \
            if st.get("show") == "next" else titled(st.get("show"))
        try:
            sims = (load_block(nxt) or {}).get("simulate") or [] if nxt else []
        except yaml.YAMLError:
            sims = []
        n = len(sims) if sims and all(isinstance(x, dict) and x.get("caption") for x in sims) else 0
        num = lambda x: isinstance(x, int) and not isinstance(x, bool) and 0 <= x <= n
        ok = lambda x: x is None or num(x) or (isinstance(x, dict) and set(x) == {"still"} and num(x["still"]))   # {still: N}: no packets
        if not st.get("show") or not n:
            errs.append("play: card steps the step's show card (show: next or a title), which must be a card with captioned steps")
        elif not (ok(cd) and cd is not None if not isinstance(cd, list) else cd and all(ok(x) for x in cd)):
            errs.append(f"play: card is a step number (0 for the start, up to {n}) or {{still: N}}, or a list with one per spoken sentence (~ keeps the last)")
    ta = st.get("type_at")
    if ta is not None and not (isinstance(ta, list) and ta and all(x is None or (isinstance(x, int) and not isinstance(x, bool) and x >= 0) for x in ta)):
        errs.append("play: type_at is a list with one entry per command of run: next: the sentence (0 first) it is typed at, or ~")
    if "label" in st and not (isinstance(st["label"], str) and 0 < len(st["label"]) <= 60):
        errs.append("play: label is a short text (60 characters) naming what the step shows")
    th = st.get("think")
    if th is not None and not (isinstance(th, int) and not isinstance(th, bool) and 1 <= th <= 15):
        errs.append("play: think is the seconds (1 to 15) the video holds on a question before it goes on")
    hl = st.get("highlight")
    if hl is not None:
        if not (isinstance(hl, str) and hl) and not (isinstance(hl, list) and hl and all(isinstance(x, str) and x for x in hl)):
            errs.append("play: highlight is a text, or a list of texts, to mark in the run: output")
        elif st.get("run") != "next":
            errs.append("play: highlight marks the output of run: next, so the step needs run: next")
    cap = st.get("capture")
    if cap is not None and (not isinstance(cap, dict) or cap.get("link") not in ends or not isinstance(cap.get("filter", ""), str)):
        errs.append("play: capture must be {link: <node:iface>, filter: <BPF filter>} on an existing link")
    u = st.get("until")
    if u is not None:
        if not isinstance(u, dict) or not u.get("cmd") or not u.get("match"):
            errs.append("play: until must be {node: <node>, cmd: <command>, match: <regex>, timeout: <seconds>}")
        else:
            if u.get("node") not in lab.nodes:
                errs.append(f"play: until node '{u.get('node')}' is not in the topology")
            try:
                re.compile(str(u["match"]))
            except re.error as e:
                errs.append(f"play: until match is not a regular expression: {e}")
            if not isinstance(u.get("timeout", 60), (int, float)) or not 0 < u.get("timeout", 60) <= 600:
                errs.append("play: until timeout is seconds, 1 to 600")
    return errs


READING_SECTIONS = ("## Check your understanding", "## Where you'll see this")


GLOSSARY = core.REPO / "labctl" / "ui" / "glossary.yaml"


# Capitalised words that aren't acronyms to teach (product names, keywords: NOT_TERMS) and protocol
# field names (IS, LS, MAX-ET: FIELD_WORDS) are data, in not_acronyms.yaml (Q70). Unlike NOT_TERMS,
# FIELD_WORDS don't make a compound like IS-IS known.
NOT_ACRONYMS = Path(__file__).with_name("not_acronyms.yaml")


_NOT_ACR = yaml.load(NOT_ACRONYMS.read_text(), Loader=_FAST) or {}


NOT_TERMS, FIELD_WORDS = set(_NOT_ACR.get("words") or []), set(_NOT_ACR.get("fields") or [])


# FRR daemon names (Gitea #347): images/frr/daemons lists every daemon the image can start (`bgpd=yes`,
# `ripd=no`, ...), so it is the one list of what a lab's `daemons:` may name. zebra, mgmtd and watchfrr
# always run and are not in it.
FRR_DAEMONS_FILE = core.REPO / "images/frr/daemons"


FRR_CORE_DAEMONS = ("zebra", "mgmtd", "watchfrr")


_FRR_NAMES: tuple[str, ...] | None = None


def frr_daemon_names() -> tuple[str, ...]:
    """The daemons named in images/frr/daemons, in file order (empty if the file is missing)."""
    global _FRR_NAMES
    if _FRR_NAMES is None:
        text = FRR_DAEMONS_FILE.read_text() if FRR_DAEMONS_FILE.is_file() else ""
        _FRR_NAMES = tuple(re.findall(r"^(\w+d)=(?:yes|no)\s*$", text, re.M))
    return _FRR_NAMES


# Restart steps (ICD §5.3, Gitea #249): FRR starts a restarted daemon from the saved configuration, so a
# workbook step that restarts one loses whatever the learner typed since the last `write memory`. The
# lint looks for commands that stop or restart an FRR daemon (kill/pkill/killall naming one, except
# signals that don't end it; systemctl/service/frrinit.sh on frr) in runnable code blocks and inline code,
# and wants a save reminder (`write memory` or `copy running-config startup-config`) in the
# RESTART_WINDOW lines before it, or in the block itself.
# The daemon names come from images/frr/daemons (frr_daemon_names), plus the ones FRR always runs.
_DAEMON = r"\b(?:" + "|".join(FRR_CORE_DAEMONS + frr_daemon_names()) + r")\b"


_KEEP_SIG = r"\s(?:-s\s*|--signal[ =]|-)(?:SIG)?(?:0|HUP|1|USR1|10|USR2|12|STOP|19|CONT|18|TSTP|20)\b"   # don't end it


RESTART_RE = re.compile(
    r"(?:^|[\s;&|'\"(])(?:kill|pkill|killall)\b(?![^;&|]*" + _KEEP_SIG + r")[^;&|]*" + _DAEMON
    + r"|\b(?:systemctl|service)\s+(?:\S+\s+)?(?:restart|stop|start|reload-or-restart)\b.*\bfrr\b"
    + r"|\bservice\s+frr\s+(?:restart|stop|start)\b|frrinit\.sh\s+(?:restart|stop|start)\b", re.I)


SAVE_RE = re.compile(r"\bwrite\s+(?:memory|mem|file)\b|\bcopy\s+running-config\s+startup-config\b", re.I)


RESTART_WINDOW = 40


_RESTART_SKIP = NO_PASTE - {"console"} | {"figure", "quiz", "mermaid", "play"}


def restart_lint(lab: Lab) -> list[str]:
    """Warnings, not errors: a step that restarts an FRR daemon with no `write memory` reminder near it."""
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if readme is None:
        return []
    text = readme
    lines = text.splitlines()
    hits = []      # (line number of the command, end line of its block, command)
    fences = []
    for m in FENCE_RE.finditer(text):
        start = text.count("\n", 0, m.start())
        end = start + m.group(0).count("\n")
        fences.append((start, end))
        lang = (m.group(1).split() or [""])[0]
        if lang in _RESTART_SKIP or lang == "text":
            continue
        for i, ln in enumerate(m.group(2).splitlines()):
            cmd = ln.strip().lstrip("$# ").strip()
            if RESTART_RE.search(cmd):
                hits.append((start + 1 + i, end, cmd))
    inside = lambda n: any(a <= n <= b for a, b in fences)
    for n, ln in enumerate(lines):
        if inside(n):
            continue
        for code in re.findall(r"`([^`\n]+)`", ln):
            if RESTART_RE.search(code.strip()):
                hits.append((n, n, code.strip()))
    out = []
    for n, end, cmd in hits:
        near = "\n".join(lines[max(0, n - RESTART_WINDOW):end + 1])
        if not SAVE_RE.search(near):
            out.append(f"README line {n + 1}: `{cmd}` restarts an FRR daemon, and nothing in the {RESTART_WINDOW} "
                       f"lines before it says `write memory` first: config typed since the last save is lost (ICD §5.3)")
    return out


# twin drift (Q69): a lab and its FRR version keep the same ## headings and the same ```figure / ```show
# titles; their commands and outputs differ. Fences are dropped first, so a "## " inside a block doesn't count.
_TWIN_FENCE_RE = re.compile(r"^(`{3,})([^\n`]*)\n.*?^\1[ \t]*$", re.M | re.S)


_TWIN_HEAD_RE = re.compile(r"^##[ \t]+(.+?)[ \t#]*$", re.M)


_TWIN_TITLE_RE = re.compile(r"^title:[ \t]*(.+?)[ \t]*$", re.M)


def twin_outline(text: str) -> tuple[list[str], list[str]]:
    """The ## headings in order, and the ```figure / ```show titles, of one README."""
    titles = []
    for m in _TWIN_FENCE_RE.finditer(text):
        if (m.group(2).split() or [""])[0] in ("figure", "show"):
            t = _TWIN_TITLE_RE.search(m.group(0))
            if t:
                titles.append(t.group(1).strip("'\""))
    heads = [h.strip() for h in _TWIN_HEAD_RE.findall(_TWIN_FENCE_RE.sub("", text))]
    return heads, titles


def twin_lint(lab: Lab, labs: dict | None = None) -> list[str]:
    """Warnings, not errors: where a lab's README and its FRR twin's (`frr_version`) drift apart, named on
    each side. Only the original warns, so a pair is reported once."""
    twin_id = (lab.data or {}).get("frr_version")
    if not twin_id or twin_id == lab.id:
        return []
    if labs is None:
        labs = {l.id: l for l in core.all_labs(include_off=True)}
    twin = labs.get(twin_id)
    # one README with version blocks (vblocks.py): the drift is in the file itself, so nothing to compare
    if not twin or not (lab.path / "README.md").exists() or not (twin.path / "README.md").exists():
        return []
    (h1, t1), (h2, t2) = twin_outline(workbook_of(lab) or ""), twin_outline(workbook_of(twin) or "")
    out = []
    q = lambda xs: "; ".join(f"'{x}'" for x in xs)
    if h1 != h2:
        only_here, only_there = [h for h in h1 if h not in h2], [h for h in h2 if h not in h1]
        parts = ([f"only in {lab.id}: {q(only_here)}"] if only_here else []) + \
                ([f"only in {twin_id}: {q(only_there)}"] if only_there else [])
        out.append(f"README ## headings differ from the FRR twin {twin_id}: "
                   + (", ".join(parts) if parts else "the same headings in a different order")
                   + " (keep the twins' outlines the same, Q69)")
    if sorted(t1) != sorted(t2):
        only_here, only_there = [t for t in t1 if t not in t2], [t for t in t2 if t not in t1]
        parts = ([f"only in {lab.id}: {q(only_here)}"] if only_here else []) + \
                ([f"only in {twin_id}: {q(only_there)}"] if only_there else [])
        out.append(f"README figure/show titles differ from the FRR twin {twin_id}: "
                   + (", ".join(parts) if parts else "a title repeats a different number of times")
                   + " (keep the twins' figures and cards the same, Q69)")
    return out


DEPRECATED_LINKS = Path(__file__).with_name("deprecated_links.yaml")


_DEPRECATED: list | None = None


def deprecated_links(rules: list | None = None) -> list[tuple[re.Pattern, str]]:
    """The moved documentation hosts (deprecated_links.yaml): [(pattern, where it lives now)]."""
    global _DEPRECATED
    if rules is None:
        if _DEPRECATED is None:
            _DEPRECATED = deprecated_links(_load_yaml(DEPRECATED_LINKS.read_text()) or [])
        return _DEPRECATED
    return [(re.compile(r["match"], re.I), r["use"]) for r in rules]


def show_gaps(readme: str) -> list[str]:
    """Titles of the Parts with no ```show card (ICD §4.2, §6: every Part gets at least one). A Part is a
    '## Part N' section or, in a lab without those (most series labs), an H2 section with a **Task N.**."""
    secs, fence = [], False
    for line in readme.splitlines():
        if line.startswith("```"):
            if not fence and line[3:].strip().split()[:1] == ["show"] and secs:
                secs[-1]["show"] = True
            fence = not fence
            continue
        if fence:
            continue
        if line.startswith("## "):
            secs.append({"title": line[3:].strip(), "show": False, "task": False})
        elif secs and re.match(r"\*\*Task \d+\.\*\*", line):
            secs[-1]["task"] = True
    parts = [x for x in secs if re.match(r"Part \d+", x["title"])] or [x for x in secs if x["task"]]
    return [x["title"] for x in parts if not x["show"]]


def part_show_lint(lab: Lab) -> list[str]:
    """Warnings, not errors: a Part with no show card, the simulation every lab must have (ICD §4.2, §6).
    Readings have no Parts to check."""
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if getattr(lab, "reading", False) or readme is None:
        return []
    return [f"Part '{t}' has no ```show card (ICD §4.2, §6: at least one per Part)"
            for t in show_gaps(readme)]


def scene_lint(lab: Lab) -> list[str]:
    """Warnings, not errors: a terminal scene card that doesn't say which real run its output comes from
    (ICD §6.1 "Scenes": every value a scene shows comes from a real run)."""
    from .scene import warnings
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if readme is None:
        return []
    text, out = readme, []
    for fm in FENCE_RE.finditer(text):
        if (fm.group(1).split()[:1] or [""])[0] != "show":
            continue
        try:
            sb = load_block(fm.group(2)) or {}
        except yaml.YAMLError:
            continue   # validate reports it
        if isinstance(sb, dict) and "scene" in sb:
            out += [f"README line {_line_of(text, fm.start())}: show '{sb.get('title') or '(untitled)'}': {w}" for w in warnings(sb)]
    return out


# lab.yaml `layers:` (the map's Layers ▾ the lab opens with, and what "↺ Lab defaults" puts back)
LAYER_LINKS = ("flows", "load", "vlans", "off")
LAYER_FLAGS = ("cp", "ifnames", "ips", "areas")
LAYER_PEERS = ("ospf", "ospf6", "bgp", "isis", "ldp", "msdp", "pim", "bfd", "lacp", "igmp", "mld", "lldp", "rpki", "bmp",
               "stp", "vrrp", "ptp", "ntp")   # labctl/ui/topo-layers.js PEER_ITEMS


def layers_errors(ly) -> list[str]:
    if ly is None:
        return []
    if not isinstance(ly, dict) or not ly:
        return ["layers: a mapping, e.g. {peering: [ospf], ips: true}"]
    errs = []
    for k, v in ly.items():
        if k == "links":
            if v not in LAYER_LINKS:
                errs.append(f"layers: links must be one of {', '.join(LAYER_LINKS)}")
        elif k in LAYER_FLAGS:
            if not isinstance(v, bool):
                errs.append(f"layers: {k} must be true or false")
        elif k == "peering":
            if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
                errs.append("layers: peering is a list of protocols, e.g. [ospf, bfd] (the others start off)")
            else:
                for x in v:
                    if x not in LAYER_PEERS:
                        near = difflib.get_close_matches(x, LAYER_PEERS, n=1)
                        errs.append(f"layers: unknown peering protocol {x!r}" + (f" (did you mean {near[0]!r}?)" if near else ""))
        else:
            errs.append(f"layers: unknown key {k!r} (links, peering, {', '.join(LAYER_FLAGS)})")
    return errs


# The top-level keys a lab.yaml may set (docs/LAB_FORMAT.md, "lab.yaml"). module, order and the other derived
# keys come from the folders, so they are not here. `id` only when `labctl move` kept it; `topology` is the old
# inline form (packs written before ADR-0016).
LAB_KEYS = {"title", "uid", "id", "aliases", "level", "duration", "tags", "summary", "objectives", "type",
            "checks", "tests", "troubleshooting", "requires", "variant_of", "views", "node_views", "layers", "web", "names", "ipam",
            "daemons", "flows", "groups", "video", "builder", "topology"}


def keys_lint(lab: Lab) -> list[str]:
    """Errors (labctl validate fails on them): a lab.yaml key labctl does not know, such as a typo (`summery:`),
    which would otherwise be ignored without a word."""
    out = []
    for k in sorted(set((lab.data or {}).get("_yaml_keys") or ()) - LAB_KEYS, key=str):
        near = difflib.get_close_matches(str(k), LAB_KEYS, n=1)
        out.append(f"lab.yaml: unknown key {k!r}" + (f" (did you mean {near[0]!r}?)" if near else "")
                   + "; labctl ignores it (docs/LAB_FORMAT.md lists the keys)")
    return out


def preset_lint(lab: Lab) -> list[str]:
    """Warnings, not errors: a workbook that names a capture preset the Capture panel doesn't have."""
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    return protocols.lint_workbook(readme) if readme is not None else []


def link_lint(lab: Lab, rules: list | None = None) -> list[str]:
    """Warnings, not errors: links to documentation hosts that moved (Q64, #648)."""
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if readme is None:
        return []
    pats = deprecated_links(rules)
    out = []
    for n, ln in enumerate(readme.splitlines(), 1):
        for url in re.findall(r"https?://[^\s<>\"'`)\]]+", ln):
            use = next((u for p, u in pats if p.search(url)), None)
            if use:
                out.append(f"README line {n}: {url} is on a moved documentation site; cite {use}")
    return out


def glossary_entry(glossary: dict, term: str, area: str | None) -> dict:
    """A term's glossary entry for one subject area (ICD §6.4): the area's sense under `senses:` if it
    has one (CO is Color-Only in networking, Central Office in voip), else the entry itself."""
    g = glossary.get(term) or {}
    return (g.get("senses") or {}).get(area) or g


def glossary_meanings(g: dict) -> list[dict]:
    """An entry's meanings (ICD §6.4): its `meanings:` list (CE is Customer Edge and Congestion
    Experienced), or the entry itself as its only meaning."""
    return [m for m in (g.get("meanings") or []) if isinstance(m, dict)] or [g]


def glossary_spellings(g: dict) -> list[str]:
    """Every accepted spelled-out form of an entry, across its meanings: expansion plus `spelled`."""
    return [e for m in glossary_meanings(g) for e in [m.get("expansion", "")] + list(m.get("spelled") or []) if e]


def _hint_names(module: str) -> set[str]:
    """The names a `module:` hint may use for a lab's module: 12-mpls is "12-mpls" or "mpls"."""
    last = str(module or "").rsplit(".", 1)[-1]
    return {str(module), last, re.sub(r"^\d+-", "", last)}


def glossary_meaning(g: dict, module: str | None, tags=()) -> dict | None:
    """The meaning of an entry for a lab in `module` with `tags` (ICD §6.4): the one meaning whose
    `module:` or `tags:` hint matches, else None (more than one meaning, none or several matching).
    The Workbook tip (app.js glossPick) chooses the same way."""
    ms = glossary_meanings(g)
    if len(ms) == 1:
        return ms[0]
    names, tags = _hint_names(module), set(tags or [])
    as_list = lambda v: [v] if isinstance(v, str) else list(v or [])
    hit = [m for m in ms if names & set(map(str, as_list(m.get("module")))) or tags & set(as_list(m.get("tags")))]
    return hit[0] if len(hit) == 1 else None


_TITLE_WORD = re.compile(r"[A-Z0-9][\w'’/.&-]*|of|and|for|to|in|on|the|a|an|with|by|over|from|per")


def _abbreviates(term: str, phrase: str) -> bool:
    """Whether a Title Case phrase spells out `term`: the phrase starts with the term's first letter and
    holds its letters in order ("Experimental" for EXP, "Traffic Conditioning Agreement" for TCA)."""
    letters = re.sub(r"[^a-z0-9]", "", term.lower())
    words = phrase.replace("*", "").replace("_", "").split()
    if not letters or not words:
        return False
    for i in range(len(words) - 1, -1, -1):   # the shortest Title Case run before the parenthesis that fits
        if not _TITLE_WORD.fullmatch(words[i]):
            break
        if words[i][0].isupper() or words[i][0].isdigit():
            rest = iter(re.sub(r"[^a-z0-9]", "", " ".join(words[i:]).lower()))
            if words[i][0].lower() == letters[0] and all(c in rest for c in letters):
                return True
    return False


def inline_expansion(term: str, text: str) -> bool:
    """Whether `text` spells `term` out in the workbook's own words (ICD §1.2): "Words (TERM)" or
    "TERM (Words)", where the words abbreviate to the term. The meaning there may differ from the
    glossary's (TCA, MF, EXP in another protocol), and it still counts as spelled out (Q67)."""
    t = re.escape(term)
    for m in re.finditer(rf"\(\**{t}s?\**[,;)]", text):
        if _abbreviates(term, " ".join(text[max(0, m.start() - 120): m.start()].split()[-10:])):
            return True
    for m in re.finditer(rf"(?<![\w-]){t}s?\**\s*\(([^()]{{3,120}})\)", text):
        if _abbreviates(term, m.group(1).split(",")[0].split(";")[0]):
            return True
    return False


# How far past a term's first use its spelled-out form may come (ICD §1.2 "at its first use"): to the end
# of that sentence, but no further than this many characters ("TERM (Words)", "TERM, the Words, ...").
GLOSS_AFTER = 160


_TERM_RE = r"(?<![\w-])([A-Z][A-Z0-9]{1,6}(?:-[A-Z][A-Z0-9]{0,6})*)s?(?![\w-])"


_GLOSSARY_CACHE: dict | None = None


def load_glossary() -> dict:
    """labctl/ui/glossary.yaml, read once."""
    global _GLOSSARY_CACHE
    if _GLOSSARY_CACHE is None:
        _GLOSSARY_CACHE = yaml.load(GLOSSARY.read_text(), Loader=_FAST) or {}
    return _GLOSSARY_CACHE


def _gloss_body(lab: Lab) -> str | None:
    """The workbook prose the glossary checks read: no code, comments, title or Reference section."""
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if readme is None:
        return None
    body = re.sub(r"```.*?```", "", readme, flags=re.S)
    body = re.sub(r"`[^`]*`", "", body)
    body = re.sub(r"<!--.*?-->", "", body, flags=re.S)   # author notes (MEASURE: …) aren't shown to learners
    # a link's URL isn't prose, its text is (#2950): [text](url) keeps [text]; <url> and a bare URL go
    body = re.sub(r"\]\([^)\s]*(?:\s+\"[^\"]*\")?\)", "]", body)
    body = re.sub(r"<?https?://[^\s>)]*>?", "", body)
    body = re.sub(r"\A#\s.*\n", "", body)        # the title: acronyms there are spelled out in the text
    return re.split(r"^## Reference\b", body, flags=re.M)[0]


def _gloss_used(body: str) -> set[str]:
    """The capitalised terms a workbook uses; a hyphenated acronym (IS-IS, RSVP-TE, SR-MPLS) is one term."""
    return {a for a in re.findall(_TERM_RE, body)
            if a not in NOT_TERMS and a not in FIELD_WORDS and not re.fullmatch(r"[A-Z]\d", a)}


# A closing recap in every lesson (ICD §4.1, §2.2; user, Dec 27, the textbook pass): `## Summary` with a
# `### Key terms` table, right before `## Check your understanding` (readings) or `## Verify` (labs).
# A warning until every lesson has one; then SUMMARY_IS_ERROR turns it into an error.
SUMMARY_IS_ERROR = False


def summary_lint(lab: Lab) -> list[str]:
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if readme is None:
        return []
    heads = re.findall(r"^(#{2,3}) +(.+?)\s*$", FENCE_RE.sub("", readme), re.M)
    at = next((i for i, (lvl, t) in enumerate(heads) if lvl == "##" and t == "Summary"), None)
    if at is None:
        return ["README: no '## Summary' section (a 5-8 line recap and a '### Key terms' table, ICD §4.1)"]
    end = next((i for i in range(at + 1, len(heads)) if heads[i][0] == "##"), len(heads))
    out = []
    if not any(lvl == "###" and t == "Key terms" for lvl, t in heads[at + 1:end]):
        out.append("README: '## Summary' has no '### Key terms' table (ICD §4.1)")
    want = "Check your understanding" if lab.data.get("type") == "reading" else "Verify"
    if any(lvl == "##" and t == want for lvl, t in heads) and (end == len(heads) or heads[end][1] != want):
        out.append(f"README: '## Summary' goes right before '## {want}' (ICD §4.1)")
    return out


# An opening in every lesson (ICD §4.1, §2.2, 1.44; user, Jan 1): `## Introduction` is the first `##`
# section: what the protocol is, the problem it solves, where it came from, and where this lab fits.
# A warning until the sweep has given every lesson one; then INTRO_IS_ERROR turns it into an error.
INTRO_IS_ERROR = False


def intro_lint(lab: Lab) -> list[str]:
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if readme is None:
        return []
    heads = re.findall(r"^## +(.+?)\s*$", FENCE_RE.sub("", readme), re.M)
    if "Introduction" not in heads:
        return ["README: no '## Introduction' section (what it is, why it exists, where this lab fits; ICD §4.1)"]
    if heads[0] != "Introduction":
        return [f"README: '## Introduction' goes first, before '## {heads[0]}' (ICD §4.1)"]
    body = re.split(r"^## ", readme.split("\n## Introduction", 1)[1], maxsplit=1, flags=re.M)[0]
    kinds = sorted({k for k in re.findall(r"^```(play|show)\b", body, re.M)})
    if kinds:   # the recorder counts only Parts: a narrated Introduction waits for a "Part 0" clip (main, Jan 1)
        return [f"README: '## Introduction' has a ```{' and ```'.join(kinds)} block; keep it in Part 1 for now (ICD §4.1)"]
    return []


def glossary_lint(lab: Lab, glossary: dict | None = None) -> list[str]:
    """Warnings: acronyms missing from the glossary (ICD §6.4), and (until GLOSS_FIRST_USE_IS_ERROR) acronyms
    not spelled out at first use (§1.2, glossary_first_use)."""
    body = _gloss_body(lab)
    if body is None:
        return []
    if glossary is None:
        glossary = yaml.load(GLOSSARY.read_text(), Loader=_FAST) or {}
    used = _gloss_used(body)
    known = lambda t: t in glossary or t in NOT_TERMS
    # a compound of known terms (HMAC-MD5, TCP-AO) needs no entry of its own; IS-IS or TI-LFA does
    part = lambda p: known(p) or known(p.rstrip("0123456789")) or re.fullmatch(r"[A-Z]\d", p)   # SHA256, L1
    # names, not terms: a known term and a number (DC1, AS64505), a compound ending in one letter (ISP-A, T1-A)
    name = lambda a: (a != a.rstrip("0123456789") and known(a.rstrip("0123456789"))) or (
        "-" in a and re.fullmatch(r"[A-Z]", a.split("-")[-1]) and all(part(p) for p in a.split("-")[:-1]))
    out = []
    unknown = sorted(a for a in used if not known(a) and not name(a)
                     and not ("-" in a and all(part(p) for p in a.split("-"))))
    if unknown:
        out.append("acronyms not in the glossary (add them, ICD §6.4): " + ", ".join(unknown[:20]))
    if not core.GLOSS_FIRST_USE_IS_ERROR:
        out += glossary_first_use(lab, glossary)
    return out


def glossary_first_use(lab: Lab, glossary: dict | None = None) -> list[str]:
    """ICD §1.2: each glossary term a workbook uses is spelled out (its `expansion`, a `spelled` form, any
    of its `meanings:`, or the workbook's own "Words (TERM)") before its first use, or in the sentence
    of that use. The lab's area picks a term's sense (`senses:`). A heading isn't a use: the prose under
    it spells the term out (headings get no hover cards either)."""
    body = _gloss_body(lab)
    if body is None:
        return []
    glossary = glossary if glossary is not None else core.load_glossary()
    # headings: same length, letters masked, so offsets stay the same as in `flat`
    masked = re.sub(r"^#{2,6}\s.*$", lambda m: re.sub(r"\S", "x", m.group(0)), body, flags=re.M)
    flat, flat_m = re.sub(r"\s+", " ", body), re.sub(r"\s+", " ", masked)   # an expansion may wrap lines
    norm = lambda t: re.sub(r"[\s-]+", " ", t).lower()   # "Link-State" and "Link State" both count
    area = (getattr(lab, "data", None) or {}).get("area")
    missing = []
    for term in sorted(t for t in _gloss_used(body) if t in glossary):
        g = glossary_entry(glossary, term, area)
        t = re.escape(term)
        # skip uses inside another term's spelled-out form: "LAN" in "Virtual Extensible LAN (VXLAN)"
        pos = next((m for m in re.finditer(rf"(?<![\w-]){t}s?(?![\w-])", flat_m)
                    if not re.match(r"[\w\s-]{0,40}\((?:L\d )?(?!" + t + r"s?\))[A-Z][\w-]*s?\)", flat[m.end():])), None)
        if not pos:
            continue
        stop = re.search(r"[.!?](?=\s|$)|\s\|\s", flat[pos.end():pos.end() + GLOSS_AFTER])
        upto = flat[: pos.end() + (stop.end() if stop else GLOSS_AFTER)]
        # an inline "TERM (Words)" may run past a sentence stop inside its parentheses
        paren = re.match(r"s?\**\s*\([^()]{3,120}\)", flat[pos.end():])
        if paren and len(upto) < pos.end() + paren.end():
            upto = flat[: pos.end() + paren.end()]
        low = norm(upto)
        spelled = [g.get("expansion", "")] + list(g.get("spelled") or []) + glossary_spellings(g)
        if not any(e and norm(e) in low for e in spelled) and not inline_expansion(term, upto):
            missing.append(term)
    return ["acronyms not spelled out at first use (ICD §1.2): " + ", ".join(missing[:20])] if missing else []


def validate_reading(lab: Lab) -> list[str]:
    """A reading lesson: no topology, checks or solution; a README that explains with diagrams and ends
    with questions and the labs that use the idea (docs/WORKBOOK_ICD.md, reading lessons)."""
    d, errs = lab.data, []
    for key in ("topology", "checks", "tests"):
        if d.get(key):
            errs.append(f"a reading lesson has no {key} (remove it, or make this a lab)")
    if (lab.path / "solution").exists():
        errs.append("a reading lesson has no solution/ folder")
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if readme is None:
        return errs + ["README.md (the lesson) is missing"]
    text = readme
    errs += mermaid_lint(text) + figure_lint(text) + quiz_lint(text) + show_lint(text, set(), {}, set(), reading=True) + hash_cut_lint(text)
    prose = FENCE_RE.sub("", text)
    if len(re.findall(r"^# (.+)$", prose, re.M)) != 1:
        errs.append("README: needs exactly one '# Title' line")
    for sec in READING_SECTIONS:
        if not re.search(rf"^{re.escape(sec)}\b", prose, re.M):
            errs.append(f"README: missing '{sec}' section")
    if not re.search(r"^```(mermaid|figure)\b", text, re.M):
        errs.append("README: a reading lesson needs at least one ```mermaid diagram or ```figure (ICD §6.3, §6.6)")
    paras = prose_blocks(text)
    for p in paras:
        if len(p.split()) > PARA_MAX:
            errs.append(f"README: {len(p.split())}-word paragraph (max {PARA_MAX}, ICD §1.2): \"{' '.join(p.split()[:8])}…\"")
    return errs


# Words of prose, excluding code, tables, headings, quotes, folds and the reference list; list items count
# (user, 2026-12-11, Q59/Q63/Q68). No total budget since Dec 26, 2026 (user: "We can discard our word count
# limits", for the depth sweep); a paragraph or list item still has at most PARA_MAX words, for readability.
PARA_MAX = 150


LIST_ITEM_RE = re.compile(r"\s*([-*+]|\d+[.)])\s+")


_SKIP_LINE_RE = re.compile(r"\s*(#|\||>|<)")


def prose_blocks(text: str) -> list[str]:
    """The prose of a README that the word budgets measure: paragraphs, plus each list item on its own
    (so PARA_MAX applies per item). Code fences, folds (<details>), the reference list, headings, table
    rows, block quotes and HTML lines are left out. `labctl validate` and scripts/review-labs.py both
    count with this, so the two always agree (Q63)."""
    body = FENCE_RE.sub("", text)
    body = re.sub(r"<details.*?</details>", "", body, flags=re.S)
    body = re.split(r"^## Reference\b", body, flags=re.M)[0]
    blocks: list[str] = []
    for para in re.split(r"\n\s*\n", body):
        cur: list[str] = []
        for line in para.splitlines():
            if not line.strip() or _SKIP_LINE_RE.match(line):
                continue
            if LIST_ITEM_RE.match(line):
                if cur:
                    blocks.append(" ".join(cur))
                cur = [LIST_ITEM_RE.sub("", line, count=1)]
            else:
                cur.append(line.strip())   # paragraph text, or a list item's continuation line
        if cur:
            blocks.append(" ".join(cur))
    return [b for b in blocks if b.split()]


def prose_words(text: str) -> int:
    """Words of prose in a README, as the budgets count them (prose_blocks)."""
    return sum(len(b.split()) for b in prose_blocks(text))


def mermaid_lint(text: str) -> list[str]:
    """Mermaid mistakes that render wrong or not at all (found 2026-11-25)."""
    errs = []
    for m in re.finditer(r"```mermaid\n(.*?)```", text, re.S):
        src = m.group(1)
        if "\\n" in src:
            errs.append("README: a mermaid diagram has a literal \\n; Mermaid shows it as text, use <br/>")
        if src.lstrip().startswith("sequenceDiagram"):
            if re.search(r"^\s*(participant|actor)\s+(link|links|box|end|alt|else|opt|loop|par|and|note)\b", src, re.M | re.I):
                errs.append("README: a sequence diagram participant uses a Mermaid keyword as its name (link, box, end…): rename it")
            if re.search(r"^\s*(Note\b|\S+\s*-[->x)]+\s*\S+\s*:).*;", src, re.M):
                errs.append("README: a ';' in a sequence-diagram message or note ends the statement there: use ','")
    return errs


# ```figure blocks (ICD §6.6), drawn by labctl/ui/figure.js; these are the same checks it makes,
# so a mistake shows in `labctl validate` and not first as a red box in the Workbook
FIG_KEYS = {"header": {"type", "title", "note", "width", "fields", "hex"}, "stack": {"type", "title", "note", "layers", "hops"},
            "labels": {"type", "title", "note", "payload", "entries", "hops"},
            "address": {"type", "title", "note", "address", "parts", "binary"}}


FIG_FIELD_KEYS = {"name", "short", "bits", "bytes", "value", "about", "highlight"}


FIG_LAYER_KEYS = {"name", "bits", "bytes", "note", "about", "group", "highlight"}


FIG_LABEL_KEYS = ("label", "tc", "ttl", "s", "name", "about", "highlight")


FIG_ADDR_PART_KEYS = {"name", "bits", "value", "about", "highlight", "group"}


def _fig_label_errors(entries, where: str) -> list[str]:
    """One MPLS label stack (RFC 3032 §2.1), top first: label 0-1048575, tc 0-7, ttl 0-255, and s (if
    given) 1 on the bottom entry only. figure.js works S out by itself."""
    if not isinstance(entries, list):
        return [f"{where}: a list of entries, top label first"]
    errs = []
    for i, e in enumerate(entries, 1):
        w = f"{where} entry {i}"
        o = e if isinstance(e, dict) else {"label": e}
        errs += [f"{w}: unknown key '{k}' (an entry takes {', '.join(FIG_LABEL_KEYS)})" for k in o if k not in FIG_LABEL_KEYS]
        for k, top in (("label", 1048575), ("tc", 7), ("ttl", 255)):
            v = o.get(k)
            if v is None:
                if k == "label":
                    errs.append(f"{w}: needs a label")
                continue
            if not isinstance(v, int) or isinstance(v, bool) or not 0 <= v <= top:
                errs.append(f"{w}: {k} is a whole number from 0 to {top} (got {v!r})")
        want = 1 if i == len(entries) else 0
        if o.get("s") is not None and o.get("s") != want:
            errs.append(f"{w}: s is {want} here (1 only on the bottom entry, RFC 3032 §2.1), not {o.get('s')!r}")
    return errs


def _fig_address_errors(spec: dict) -> list[str]:
    import ipaddress
    raw = str(spec.get("address") or "").strip()
    try:
        addr = ipaddress.ip_address(re.sub(r"/\d+$", "", raw))
    except ValueError:
        return [f"address: {raw!r} is not an IPv4 or IPv6 address"]
    total, errs, used = addr.max_prefixlen, [], 0
    parts = spec.get("parts")
    if not isinstance(parts, list) or not parts:
        return ["address: needs a parts: list (from the left, each with name and bits)"]
    for i, p in enumerate(parts, 1):
        w = f"part {i}" + (f" ({p.get('name')})" if isinstance(p, dict) and p.get("name") else "")
        if not isinstance(p, dict) or not p.get("name"):
            errs.append(f"{w}: needs a name")
            continue
        errs += [f"{w}: unknown key '{k}'" for k in p if k not in FIG_ADDR_PART_KEYS]
        b = p.get("bits")
        if not isinstance(b, int) or isinstance(b, bool) or b < 1:
            errs.append(f"{w}: bits is a whole number of bits (got {b!r})")
        else:
            used += b
    if used > total:
        errs.append(f"address: the parts add up to {used} bits; an IPv{addr.version} address has {total}")
    if spec.get("binary") and addr.version != 4:
        errs.append("address: binary: true is for IPv4 addresses (an IPv6 address is 128 bits, too wide)")
    return errs


def _fig_hex_errors(hexs, fields: list) -> list[str]:
    """hex: on a header figure: whole bytes, as many as the fields (at least those before a variable one)."""
    if not isinstance(hexs, str):
        return ["hex: quote the bytes (hex: \"03 06 40 00\"): unquoted, YAML may read them as a number"]
    t = re.sub(r"[\s:,.\-]+", "", re.sub(r"0x", "", hexs, flags=re.I))
    if not t or not re.fullmatch(r"[0-9a-fA-F]+", t) or len(t) % 2:
        return [f"hex: give whole bytes in hex, e.g. \"45 00 00 54\" (got {hexs[:40]!r})"]
    n, fixed, open_ = len(t) // 2, 0, False
    for f in fields:
        bits = _fig_size(f, "")[0] if isinstance(f, dict) else None
        if bits is None:
            open_ = True
            break
        fixed += bits
    if not open_ and n != fixed // 8:
        return [f"hex: {n} bytes, but the fields add up to {fixed // 8}"]
    if open_ and n < fixed // 8:
        return [f"hex: {n} bytes, fewer than the {fixed // 8} before the first variable field"]
    return []


def _fig_size(f: dict, where: str) -> tuple[int | None, str | None]:
    """(bits, None) for a fixed size, (None, None) for a variable one, or (None, error)."""
    if ("bits" in f) == ("bytes" in f):
        return None, f"{where}: give bits or bytes (one of them)"
    unit = "bits" if "bits" in f else "bytes"
    v = f[unit]
    if isinstance(v, int) and not isinstance(v, bool) and v >= 0:     # 0: an empty field (a keepalive's data)
        return (v if unit == "bits" else v * 8), None
    if v in ("var", "variable") or (isinstance(v, str) and re.fullmatch(r"\d+\s*[-–]\s*\d+", v)):
        return None, None
    return None, f"{where}: {unit} must be a whole number (0 for an empty field), \"var\" or a range like \"46-1500\" (got {v!r})"


def figure_errors(body: str, line0: int | None = None) -> list[str]:
    """Problems with one ```figure block (its YAML source); line0 is the README line of its ``` fence."""
    # YAML reads 0x8100 as the number 33024, and the figure would show that: values in hex must be quoted
    if re.search(r"\b(value|note)\s*:\s*0x[0-9a-fA-F]", body):
        return ["a hex value must be quoted (value: \"0x8100\"): unquoted, YAML turns it into a decimal number"]
    try:
        spec = load_block(body)
    except yaml.YAMLError as e:
        return [yaml_block_error(e, body, line0)]
    if not isinstance(spec, dict):
        return ["a figure is a YAML mapping with a type:"]
    kind = spec.get("type")
    if kind not in FIG_KEYS:
        return [f"figure type {kind!r} is not one of {', '.join(FIG_KEYS)}"]
    errs = [f"unknown key '{k}' (a {kind} figure takes {', '.join(sorted(FIG_KEYS[kind]))})" for k in spec if k not in FIG_KEYS[kind]]
    if not spec.get("title"):
        errs.append("needs a title: (it names the figure for screen readers too)")
    if kind == "labels":
        if ("entries" in spec) == ("hops" in spec):
            return errs + ["labels: give entries: (one stack) or hops: (a stack per hop), not both"]
        if "entries" in spec:
            if not isinstance(spec["entries"], list) or not spec["entries"]:
                return errs + ["labels: entries is a list, top label first"]
            return errs + _fig_label_errors(spec["entries"], "labels:")
        hops = spec["hops"]
        if not isinstance(hops, list) or not hops:
            return errs + ["labels: hops is a list"]
        for i, h in enumerate(hops, 1):
            if not isinstance(h, dict) or not h.get("at"):
                errs.append(f"hop {i}: needs at: (where on the path, e.g. \"r1 → r2\")")
                continue
            errs += [f"hop {i}: unknown key '{k}' (a hop takes at, labels, payload)" for k in h if k not in ("at", "labels", "payload")]
            errs += _fig_label_errors(h.get("labels") or [], f"hop {i}")
        return errs
    if kind == "address":
        return errs + _fig_address_errors(spec)
    if kind == "header":
        fields = spec.get("fields")
        if not isinstance(fields, list) or not fields:
            return errs + ["header: needs a fields: list"]
        width = spec.get("width", 32)
        if width not in (8, 16, 32):
            errs.append("header: width is 8, 16 or 32 bits per row")
            width = 32
        fixed, var, pos = 0, 0, 0
        for i, f in enumerate(fields, 1):
            where = f"field {i}" + (f" ({f.get('name')})" if isinstance(f, dict) and f.get("name") else "")
            if not isinstance(f, dict) or not f.get("name"):
                errs.append(f"{where}: needs a name")
                continue
            errs += [f"{where}: unknown key '{k}'" for k in f if k not in FIG_FIELD_KEYS]
            bits, e = _fig_size(f, where)
            if e:
                errs.append(e)
            elif bits is None:
                var, pos = var + 1, 0          # a variable field ends its row
            else:
                if bits == 0 and pos:
                    errs.append(f"{where}: a 0-byte field starts a row: the fields before it end part-way through one")
                fixed, pos = fixed + bits, (pos + bits) % width
        if not var and fixed % 8:
            errs.append(f"header: the fields add up to {fixed} bits, not whole bytes")
        if "hex" in spec and not errs:
            errs += _fig_hex_errors(spec["hex"], fields)
        return errs
    layers = spec.get("layers")
    if not isinstance(layers, list) or not layers:
        return errs + ["stack: needs a layers: list (outermost first)"]
    names = []
    for i, l in enumerate(layers, 1):
        if not isinstance(l, dict) or not l.get("name"):
            errs.append(f"layer {i}: needs a name")
            continue
        names.append(str(l["name"]))
        errs += [f"layer {i} ({l['name']}): unknown key '{k}'" for k in l if k not in FIG_LAYER_KEYS]
        if "bits" in l or "bytes" in l:
            e = _fig_size(l, f"layer {i} ({l['name']})")[1]
            if e:
                errs.append(e)
    if len(set(names)) != len(names):
        errs.append("stack: two layers share a name")
    hops = spec.get("hops") or []
    if not isinstance(hops, list):
        return errs + ["stack: hops is a list"]
    for i, h in enumerate(hops, 1):
        if not isinstance(h, dict) or not h.get("at"):
            errs.append(f"hop {i}: needs at: (where on the path, e.g. \"r1 → r2\")")
            continue
        errs += [f"hop {i}: unknown key '{k}' (a hop takes at, values, drop)" for k in h if k not in ("at", "values", "drop")]
        for k in (h.get("values") or {}):
            if str(k) not in names:
                errs.append(f"hop {i}: values names '{k}', which is not a layer")
        for k in (h.get("drop") or []):
            if str(k) not in names:
                errs.append(f"hop {i}: drop names '{k}', which is not a layer")
    return errs


def figure_lint(text: str) -> list[str]:
    errs = []
    for n, m in enumerate(re.finditer(r"^```figure[^\n]*\n(.*?)^```", text, re.S | re.M), 1):
        errs += [f"README: figure {n}: {e} (ICD §6.6)" for e in figure_errors(m.group(1), _line_of(text, m.start()))]
    return errs


# ```quiz blocks (ICD §6.7): one "Check your understanding" question, checked the same way quiz.js does
QUIZ_KEYS, QUIZ_CHOICE_KEYS = ("question", "choices", "multi"), ("text", "correct", "why")


SEALED = ("/pyite-init.sh", "/pyite-radios.sh")   # a node's setup scripts, bound read-only from configs/


# Each is a bind mount, so rm alone fails (busy): unmount it, then remove the empty file docker made for it.
# Prints the scripts still there (a node without CAP_SYS_ADMIN can't unmount).
def seal_sh(paths=SEALED) -> str:
    # an image without umount (Keycloak's UBI micro base) carries BusyBox's
    return ("for f in " + " ".join(paths) + "; do [ -e \"$f\" ] || continue; { umount \"$f\" || busybox umount \"$f\"; } 2>/dev/null; "
            "rm -f \"$f\" 2>/dev/null; [ -e \"$f\" ] && echo \"$f\"; done; true")


# What a learner on the node could still read a setup script through: the file, or a process holding it open.
EXPOSED_SH = ("for f in " + " ".join(SEALED) + "; do [ -e \"$f\" ] && echo \"file $f\"; done; "
              "for d in /proc/[0-9]*/fd/*; do case \"$(readlink \"$d\" 2>/dev/null)\" in "
              + "|".join(f"*{p}*" for p in SEALED) + ") echo \"open $d\";; esac; done; true")


def exposed(lab) -> list[str]:
    """`node: what` for each way a troubleshooting lab's setup script is still readable on a node (the
    strict test, scripts/test-labs.py, fails the lab on any). Empty for other labs."""
    if not core.is_troubleshooting(lab):
        return []
    out = []
    for n in lab.nodes:
        try:
            r = priv.node_exec(lab, n, ["sh", "-c", EXPOSED_SH], user="0", timeout=30)
        except subprocess.TimeoutExpired:
            out.append(f"{n}: no answer")
            continue
        out += [f"{n}: {line}" for line in r.stdout.splitlines() if line.strip()]
        if r.returncode:
            out.append(f"{n}: exit {r.returncode}")
    return out


def seal(lab, nodes=None) -> list[str]:
    """Take a troubleshooting lab's setup scripts off its nodes once they ran (Gitea #1854): each one
    plants that node's faults, so `cat /pyite-init.sh` would solve the tickets. containerlab's exec runs
    them before deploy returns (the guest VM's pyite-vm init too), and nothing reads them afterwards:
    checks, solve and verify work on the node's state. Other labs keep them (basics-linux-scripting
    reads /pyite-init.sh). A restarted container gets its binds back, so labctl agent seals it again.
    Returns the nodes where a script is still readable."""
    if not core.is_troubleshooting(lab):
        return []
    left = []
    for n in nodes if nodes is not None else list(lab.nodes):
        try:
            r = priv.node_exec(lab, n, ["sh", "-c", seal_sh()], user="0", timeout=30)
        except subprocess.TimeoutExpired:
            left.append(n)
            continue
        if r.returncode or r.stdout.strip():
            left.append(n)
    return left


def troubleshooting_lint(lab) -> list[str]:
    """A troubleshooting lab plants its faults in its nodes' setup scripts, which labctl takes off the nodes
    once they ran (seal, #1854). A node's own exec: lines stay in the .clab.yml, which the VS Code extension
    shows, so they go into the node's script instead (an FRR node: an `init:` script beside its config)."""
    errs = []
    flag = (lab.data or {}).get("troubleshooting")
    if flag is not None and not isinstance(flag, bool) and flag != "drill":
        errs.append("troubleshooting: must be true, false or drill")
    if not core.is_troubleshooting(lab):
        return errs
    for n, spec in lab.nodes.items():
        if spec.get("exec"):
            errs.append(f"node {n}: a troubleshooting lab keeps node setup in the node's script, not exec: (the "
                        f".clab.yml shows it, and so the faults; #1854)")
    return errs


def is_troubleshooting(lab) -> bool:
    """A troubleshooting lab: its tickets hide faults, so it gets no quizzes, play steps, levers or runs
    (Gitea #73). Every guard asks this, never the id's suffix: `*-troubleshooting-frr`,
    `inet-troubleshooting-2` and the tshoot-* ticket labs count too; the tshoot readings and primer don't.
    `troubleshooting: true` in lab.yaml makes any other lab one, `false` takes it out, and `drill` makes it an
    incident drill: a troubleshooting lab whose workbook may keep quizzes on the process (is_drill)."""
    d = getattr(lab, "data", None) or {}
    if d.get("type") == "reading":
        return False
    flag = d.get("troubleshooting")   # lab.yaml says so (true, or drill for an incident drill, #1854); else its id
    if isinstance(flag, bool) or flag == "drill":
        return flag is not False
    return "troubleshooting" in lab.id or lab.id.startswith("tshoot-")


def is_drill(lab) -> bool:
    """An incident drill (`troubleshooting: drill`, ICD §6.7): faults sealed and no play steps, like any
    troubleshooting lab, but its Parts may close with quizzes, which must not name the fault."""
    return (getattr(lab, "data", None) or {}).get("troubleshooting") == "drill"


def quiz_errors(body: str) -> list[str]:
    """Errors in one ```quiz block's YAML: a question, 2-5 choices, each with text and why, one correct."""
    try:
        spec = load_block(body)
    except yaml.YAMLError as e:
        return [f"not valid YAML: {str(e).splitlines()[0]}"]
    if not isinstance(spec, dict):
        return ["a quiz is a YAML mapping with question: and choices:"]
    errs = [f"unknown key '{k}' (a quiz takes {', '.join(QUIZ_KEYS)})" for k in spec if k not in QUIZ_KEYS]
    if spec.get("multi"):
        errs.append("multi: true is reserved for later; a quiz has exactly one right choice for now")
    q = spec.get("question")
    if not isinstance(q, (str, int, float)) or not str(q).strip():
        errs.append("needs a question: (one line of text)")
    choices = spec.get("choices")
    if not isinstance(choices, list):
        return errs + ["needs a choices: list (2 to 5 choices)"]
    if not 2 <= len(choices) <= 5:
        errs.append(f"has {len(choices)} choices; give 2 to 5")
    right, seen = 0, set()
    for i, c in enumerate(choices, 1):
        if not isinstance(c, dict):
            errs.append(f"choice {i}: is a mapping with text: and why: (and correct: true on the right one)")
            continue
        errs += [f"choice {i}: unknown key '{k}' (a choice takes {', '.join(QUIZ_CHOICE_KEYS)})" for k in c if k not in QUIZ_CHOICE_KEYS]
        for k in ("text", "why"):
            v = c.get(k)
            if not isinstance(v, (str, int, float)) or not str(v).strip():
                errs.append(f"choice {i}: needs {k}:" + (" (why this choice is right or wrong, 1-2 sentences)" if k == "why" else ""))
        if "correct" in c and not isinstance(c["correct"], bool):
            errs.append(f"choice {i}: correct is true or false, not {c['correct']!r}")
        right += c.get("correct") is True
        t = str(c.get("text", "")).strip().lower()
        if t and t in seen:
            errs.append(f"choice {i}: the same text as an earlier choice")
        seen.add(t)
    if right != 1:
        errs.append(f"{right} choices are marked correct: true; exactly one must be")
    return errs


def quiz_lint(text: str, troubleshooting: bool = False) -> list[str]:
    """Every ```quiz block in a README, with its line number. Troubleshooting labs have none (they could hint
    at the fault)."""
    errs = []
    for m in FENCE_RE.finditer(text):
        if (m.group(1).split()[:1] or [""])[0] != "quiz":
            continue
        where = f"README line {text.count(chr(10), 0, m.start()) + 1}: quiz"
        if troubleshooting:
            errs.append(f"{where}: troubleshooting labs have no quiz blocks: a question could hint at the fault (ICD §6.7)")
            continue
        errs += [f"{where}: {e} (ICD §6.7)" for e in quiz_errors(m.group(2))]
    return errs


def validate_workbook(lab: Lab) -> list[str]:
    """Lint README.md against the rules in docs/WORKBOOK_ICD.md that a machine can check."""
    readme = workbook_of(lab)   # rendered: an FRR version's comes from its base lab (vblocks.py)
    if readme is None:
        return ["README.md (the workbook) is missing"]
    text = readme
    errs = mermaid_lint(text) + figure_lint(text) + quiz_lint(text, core.is_troubleshooting(lab) and not is_drill(lab)) + hash_cut_lint(text)
    prose = FENCE_RE.sub("", text)
    # ICD §1.2: teach, don't recite. Folds, tables, headings and the reference list don't count.
    if not lab.data.get("builder"):
        paras = prose_blocks(text)
        for p in paras:
            n = len(p.split())
            if n > PARA_MAX:
                errs.append(f"README: {n}-word paragraph (max {PARA_MAX}, ICD §1.2): \"{' '.join(p.split()[:8])}…\"")
    h1 = re.findall(r"^# (.+)$", prose, re.M)
    if len(h1) != 1:
        errs.append(f"README: needs exactly one '# Title' line (found {len(h1)})")
    # labs made in the lab builder are personal sandboxes; curriculum labs follow the full outline
    required = ("## Scenario", "## Verify") if lab.data.get("builder") else ("## Scenario", "## Verify", "## Further consideration", "## Reference")
    if lab.series and not core.is_troubleshooting(lab):
        required += ("## Security lens",)
    for sec in required:
        if not re.search(rf"^{sec}\b", prose, re.M):
            errs.append(f"README: missing '{sec}' section")
    if not any(lab.id.startswith(m) for m in re.findall(r"labctl check ([\w-]+)", text)):
        errs.append(f"README: the Verify section should show `labctl check {lab.id}`")
    adj = {}
    for l in lab.links:
        adj.setdefault(l.a, set()).add(l.b)
        adj.setdefault(l.b, set()).add(l.a)
    ends = {f"{l.a}:{l.a_if}" for l in lab.links} | {f"{l.b}:{l.b_if}" for l in lab.links}
    from . import radios   # a node's radio (sensor:mon0) is a capture point too (ADR-0018)
    radio_ends = frozenset(f"{n}:{i}" for n, names in radios.radio_nodes(lab.nodes).items() for i in names)
    prev_info, prev_end = None, 0
    plays = 0
    for fm in FENCE_RE.finditer(text):
        info, body = fm.group(1).strip(), fm.group(2)
        gap, prev = text[prev_end:fm.start()], prev_info
        prev_info, prev_end = info, fm.end()
        lang = (info.split()[:1] or [""])[0]
        if lang == "vendors":
            errs += [f"README: {e}" for e in _vendor_errors(body, prev, gap)]
            continue
        if lang == "play":
            plays += 1
            errs += [f"README: {e}" for e in _play_errors(lab, body, text[fm.end():], ends, text[:fm.start()])]
            continue
        if lang in ("figure", "quiz"):       # figure_lint and quiz_lint check them
            continue
        if info.split()[:1] == ["mermaid"]:
            first = next((l.strip() for l in body.splitlines() if l.strip() and not l.strip().startswith("%%")), "")
            if first.split()[:1] and first.split()[0] not in MERMAID_TYPES:
                errs.append(f"README: mermaid diagram type '{first.split()[0]}' is not one of {', '.join(MERMAID_TYPES)} (ICD §6.3)")
            continue
        if info.split()[:1] != ["show"]:
            errs += [f"README: {e}" for e in traffic_errors(body, max_secs=60, ecmp=ecmp_cmds(lab))]
        m = PIN_RE.search(" " + info)
        if m and m.group(1) not in lab.nodes:
            errs.append(f"README: code block pinned to unknown node '{m.group(1)}' ({info})")
        if info.split()[:1] != ["show"]:
            continue
        try:
            sb = load_block(body) or {}
        except yaml.YAMLError as e:
            errs.append(f"README: show block {yaml_block_error(e, fm.group(2), _line_of(text, fm.start()))} (ICD §6.1)")
            continue
        errs += [f"README: {e}" for e in show_block_errors(sb, set(lab.nodes), adj, ends, radio_ends=radio_ends)]
        errs += pdu_lint(sb, text, fm)
    if plays and core.is_troubleshooting(lab):
        errs.append("README: troubleshooting labs have no play steps: playing the fixes gives the tickets away (ICD §6.5)")
    return errs
