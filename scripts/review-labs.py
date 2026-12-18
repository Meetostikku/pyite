#!/usr/bin/env python3
"""Review a finished module: validate and accept-test each lab, then write a one-page report.

Usage (inside the VM, as root):
    python3 scripts/review-labs.py --module ospf ospf-              # every lab whose id starts with ospf-
    python3 scripts/review-labs.py --module rw-bgp bgp-01-ebgp-fundamentals bgp-02-ibgp-route-reflection

Reports go to reviews/<module>-<date>.md, with one line per run appended to reviews/INDEX.md.
Reviews take a lock, so only one runs at a time however many modules finish together.
Set NO_TEST=1 to skip the live acceptance test (static checks only). --stdout prints the report
instead of writing it: agents use `NO_TEST=1 ... --stdout --module self <id>` to check their own work.

From a worktree copy (Gitea #245): the default lock, .run/review.lock, sits in the folder `sudo labctl`
creates as root, so a non-root run can't open it. Give the lock another path:
    NO_TEST=1 python3 scripts/review-labs.py --stdout --module self <id>          # static: no lock, no root
    sudo -n python3 scripts/review-labs.py --lock ./review.lock --module m <id>   # live (test-labs needs root)
Reviews running from different copies only queue behind each other when they share a lock path.
On the Mac, the system python3 has no PyYAML: run it with the repo's venv, `.venv/bin/python
scripts/review-labs.py ...` (static checks only; live tests run inside the VM).
"""
from __future__ import annotations

import argparse
import fcntl
import os
import re
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import core  # noqa: E402

import yaml  # noqa: E402

REVIEWS = REPO / "reviews"


def lab_ids(patterns: list[str]) -> list[str]:
    """Lab ids matching each pattern: an id, a prefix ending in '-', or a series id (all its labs)."""
    labs = core.all_labs()
    out = []
    for pat in patterns:
        out += sorted(l.id for l in labs if l.id == pat or (pat.endswith("-") and l.id.startswith(pat))
                      or (l.series and l.series["id"] == pat))
    return list(dict.fromkeys(out))


SERIES_RESULTS: dict[str, tuple[str, list[str], str]] = {}


def accept_series(series_id: str):
    """A series is tested end to end on one deploy (test-labs.sh <series>): results for each of its labs."""
    env = {**os.environ, "SETTLE": os.environ.get("SETTLE", "45"), "WAIT": os.environ.get("WAIT", "240")}
    try:
        p = subprocess.run([str(REPO / "scripts/test-labs.sh"), series_id], capture_output=True, text=True,
                           timeout=3600, env=env, cwd=REPO)
        out = p.stdout + p.stderr
    except subprocess.TimeoutExpired as e:
        subprocess.run(["labctl", "stop", series_id], capture_output=True)
        out = str(e)
    SERIES_RESULTS.update(parse_results(out))


def parse_results(out: str) -> dict:
    """test-labs output → {lab id: (verdict, problem checks, summary line)}. Problem checks are those that
    failed after the solution and those that passed before it (PASSED-BEFORE), each lab from its own block."""
    blocks = dict(re.findall(r"^=+ (\S+)\n(.*?)(?=^=+ |\Z)", out, re.M | re.S))
    res = {}
    for line in out.splitlines():
        m = re.match(r"^(OK|BAD|DEPLOY-FAIL)\s+(\S+)", line)
        if m:
            block = blocks.get(m.group(2), "")
            fails = sorted(set(re.findall(r"^\s+FAIL\s+\[[^\]]+\]\s+(.+)", block, re.M)))
            early = sorted(set(re.findall(r"PASSED-BEFORE\s+\[[^\]]+\]\s+(.+)", block)))
            res[m.group(2)] = (m.group(1), fails + [f"{x} (passed before the solution)" for x in early], line)
    return res


TSHOOT = re.compile(r"-troubleshooting(?:-\d+)?(?:-[a-z]+)?$")   # basics-troubleshooting, inet-troubleshooting-2, ospf-troubleshooting-frr
SOL_TOKEN = re.compile(r"(?<![\w.:/-])("
                       r"\d+(?:\.\d+){3,}(?:/\d+)?"                   # IPv4 address or prefix, IS-IS NET
                       r"|(?:target:)?\d{3,}:\d+(?::\d+)?"              # route targets and distinguishers (not tc handles)
                       r"|[0-9a-f]{1,4}(?::[0-9a-f]{0,4}){2,}(?:/\d+)?"  # IPv6 address or prefix
                       r"|[a-z][a-z0-9]*(?:[._][a-z0-9]+)+"             # sysctl and option names: net.ipv4.tcp_rmem
                       r"|[a-z][a-z0-9]*(?:-[a-z][a-z0-9]*)+"           # knobs: aggregate-id, hello-interval
                       r"|\d{3,}[a-z]*"                                # values: 1376, 500kbit, 131072
                       r")(?![\w.:/-])", re.I)
GENERIC = re.compile(r"^(eth|ethernet|lo|bond|lag|irb|br|gre|vlan|dev|ip|ipv[46]|set|delete|no|exit|interface|router|"
                     r"network-instance|subinterface|true|false)\b|^\d{1,2}$", re.I)


def fault_tokens(lab) -> set[str]:
    """Distinctive tokens a troubleshooting lab's fixes use (Gitea #22): values a solution adds that no
    starting config has (the fix), and values on its no/delete/del lines (the fault)."""
    sol, cfg = lab.path / "solution", lab.path / "configs"
    if not sol.is_dir():
        return set()
    base = " ".join(f.read_text(errors="ignore") for f in cfg.rglob("*") if f.is_file()) if cfg.is_dir() else ""
    base_tokens = {m.lower() for m in SOL_TOKEN.findall(base)}
    out = set()
    for f in sol.rglob("*"):
        if not f.is_file():
            continue
        lines = [l.split("#", 1)[0].strip() for l in f.read_text(errors="ignore").splitlines()]
        lines = [l for l in lines if l and not l.startswith("!")]
        rm = lambda l: re.match(r"(no|delete|del)\b", l) or re.search(r"\b(del|delete)\b", l)
        added = {tok for l in lines if not rm(l) for tok in SOL_TOKEN.findall(l)}
        removed = {tok for l in lines if rm(l) for tok in SOL_TOKEN.findall(l)}
        keep = lambda tok: not GENERIC.match(tok) and (len(tok) >= 4 or tok.isdigit())
        out |= {tok for tok in added if keep(tok) and tok.lower() not in base_tokens}   # the fix's new values
        out |= {tok for tok in removed - added if keep(tok)}                           # the fault's old values
    return out


def leak_lint(lab, readme: str) -> list[str]:
    """Warn when a troubleshooting README names a token from its own fixes (a heuristic, Gitea #22)."""
    toks = fault_tokens(lab)
    if not toks:
        return []
    # the addressing table (the first table after ## Scenario) legitimately lists addresses
    table = re.search(r"^## Scenario\b.*?((?:^\|[^\n]*\n)+)", readme, re.M | re.S)
    if table:
        toks = {t for t in toks if t.lower() not in table.group(1).lower()}
    # a token the lab must name (a task's spec, an output field it teaches): <!-- leak-ok: ip_tos 24001 -->
    ok = {t.lower() for m in re.findall(r"<!--\s*leak-ok:(.*?)-->", readme, re.S) for t in m.split()}
    toks = {t for t in toks if t.lower() not in ok}
    text = re.split(r"^## Reference\b", readme, flags=re.M)[0]
    hits = sorted(t for t in toks if re.search(r"(?<![\w.:/-])" + re.escape(t) + r"(?![\w:/-]|\.\w)", text, re.I))
    return [f"names tokens from its own solution (fault leak? Gitea #20-22): {', '.join(hits[:12])}"] if hits else []


def quiz_gaps(readme: str) -> list[str]:
    """Parts with no ```quiz closing them (ICD §6.7). A Part is a '## Part N' section or, in a lab without
    those (most series labs), an H2 section with a **Task N.** in it."""
    secs, fence = [], False
    for line in readme.splitlines():
        if line.startswith("```"):
            if not fence and line[3:].strip().split()[:1] == ["quiz"] and secs:
                secs[-1]["quiz"] = True
            fence = not fence
            continue
        if fence:
            continue
        if line.startswith("## "):
            secs.append({"title": line[3:].strip(), "quiz": False, "task": False})
        elif secs and re.match(r"\*\*Task \d+\.\*\*", line):
            secs[-1]["task"] = True
    parts = [x for x in secs if re.match(r"Part \d+", x["title"])] or [x for x in secs if x["task"]]
    return [x["title"] for x in parts if not x["quiz"]]


# Words that say messages or state move between nodes (ROADMAP "More simulations in every lab"): a Part
# that uses them, or draws a sequenceDiagram, explains an exchange a ▶ Simulate card could show.
EXCHANGE = re.compile(r"\b(?:sends?|sent|floods?|flooded|flooding|repl(?:y|ies|ied)|acknowledg\w*|handshake|"
                      r"advertis\w+|withdraw\w*|exchang\w+|Hellos?|UPDATEs?|KEEPALIVEs?|OPEN|NOTIFICATION|LSAs?|"
                      r"LSPs?|BPDUs?|SYN|DISCOVER|OFFER|INVITE|Joins?|Prunes?|PDUs?|messages?)\b")


def sim_gaps(readme: str, min_hits: int = 3) -> list[str]:
    """Parts that describe message exchanges but have no ```show card that simulates them (no `simulate:`
    or `engine:`; a live-only card doesn't count). A Part is found as quiz_gaps finds it. An exchange is a
    sequenceDiagram in the Part, or at least `min_hits` exchange words in its prose."""
    secs, fence, body = [], None, []
    for line in readme.splitlines():
        if line.startswith("```"):
            if fence is None:
                fence, body = (line[3:].strip().split() or [""])[0], []
            else:
                if secs and fence == "show":
                    try:
                        card = yaml.safe_load("\n".join(body)) or {}
                    except yaml.YAMLError:
                        card = {}
                    secs[-1]["sim"] |= isinstance(card, dict) and bool(card.get("simulate") or card.get("engine"))
                if secs and fence == "mermaid" and body and body[0].strip().startswith("sequenceDiagram"):
                    secs[-1]["hits"] += min_hits
                fence = None
            continue
        if fence is not None:
            body.append(line)
            continue
        if line.startswith("## "):
            secs.append({"title": line[3:].strip(), "sim": False, "task": False, "hits": 0})
        elif secs:
            if re.match(r"\*\*Task \d+\.\*\*", line):
                secs[-1]["task"] = True
            secs[-1]["hits"] += len(EXCHANGE.findall(line))
    parts = [x for x in secs if re.match(r"Part \d+", x["title"])] or [x for x in secs if x["task"]]
    # a lab with one Part may simulate it in its Concepts section (srv6-usid-f3216-locator): that counts
    if len(parts) == 1 and any(x["sim"] for x in secs if x["title"].startswith("Concepts")):
        return []
    return [x["title"] for x in parts if x["hits"] >= min_hits and not x["sim"]]


def static(lab_id: str, glossary: dict) -> dict:
    """What a reviewer would check by eye, counted: ICD rules this session added, plus lint."""
    r = {"errors": [], "warnings": [], "facts": {}}
    try:
        lab = core.find_lab(lab_id)
        r["errors"] = core.validate(lab)
    except Exception as e:  # a lab.yaml that doesn't load
        r["errors"] = [f"lab does not load: {e}"]
        return r
    path = lab.path
    readme = (path / "README.md").read_text() if (path / "README.md").exists() else ""
    parts = re.findall(r"^## Part \d+", readme, re.M)
    sol = path / "solution"
    tasks = sorted(int(m) for m in re.findall(r"\*\*Task (\d+)\.\*\*", readme))
    task_dirs = sorted(d.name for d in sol.iterdir() if d.is_dir()) if sol.is_dir() else []
    f = r["facts"]
    f["parts"] = len(parts)
    f["tasks"] = len(tasks)
    f["diagrams"] = readme.count("```mermaid")
    f["show cards"] = len(re.findall(r"^```show", readme, re.M))
    f["predicts"] = readme.count("**Predict")
    f["what-ifs"] = len(re.findall(r"^### What if", readme, re.M))
    f["vendor tabs"] = len(re.findall(r"^```vendors", readme, re.M))
    f["quizzes"] = len(re.findall(r"^```quiz", readme, re.M))
    # counted exactly as `labctl validate`'s budget lint counts them, list items included (Q63)
    f["words of prose"] = core.prose_words(readme)

    w = r["warnings"]
    if parts and f["diagrams"] + f["show cards"] < len(parts):
        w.append(f"{f['diagrams'] + f['show cards']} diagrams/show cards for {len(parts)} Parts (ICD §6.3: at least one per Part)")
    if not lab.reading:   # a reading's cards are checked by stage-overlap and validate, not per Part
        w += [f"Part '{t}' describes message exchanges but has no ▶ Simulate card (ICD §6: one per Part where "
              "messages or state move between nodes, before the task it explains)" for t in sim_gaps(readme)]
    if tasks and not task_dirs:
        w.append("solution is per node, not per task (ICD §2: solution/task<N>/)")
    want_vendors = 1 if lab.series else 3     # a series lab teaches one idea: its key config and verify command
    if f["vendor tabs"] < want_vendors and not TSHOOT.search(lab_id) and not lab.reading:
        w.append(f"{f['vendor tabs']} vendor blocks (ICD §5.4: {'at least one per series lab' if lab.series else 'three to six per lab'}, verify commands and config)")
    if lab.series and not f["predicts"] and not TSHOOT.search(lab_id):
        w.append("no Predict prompt (a series lab still gets one, before its task)")
    if parts and f["predicts"] < len(parts):
        w.append(f"{f['predicts']} Predict prompts for {len(parts)} Parts")
    if not TSHOOT.search(lab_id) and not lab.reading:   # warn, so sweeps can find the gaps
        w += [f"Part '{t}' has no ```quiz closing it (ICD §6.7: 1-3 questions on what the Part taught)"
              for t in quiz_gaps(readme)]
    w += core.glossary_lint(lab, glossary) + core.preset_lint(lab)
    if TSHOOT.search(lab_id):
        w += leak_lint(lab, readme)
    if re.search(r"^\| .* \|\n\|[-| ]+\|\n(\| `?[A-Z]{2,}`? \|.*\n){4,}", readme, re.M):
        w.append("a table of terms; check each term also has an example (ICD §1.2)")
    return r


def accept(lab_id: str) -> tuple[str, list[str], str]:
    """Run scripts/test-labs.sh for one lab: (OK/BAD/DEPLOY-FAIL, failing checks, log tail)."""
    env = {**os.environ, "SETTLE": os.environ.get("SETTLE", "45"), "WAIT": os.environ.get("WAIT", "240")}
    try:
        p = subprocess.run([str(REPO / "scripts/test-labs.sh"), lab_id], capture_output=True, text=True,
                           timeout=1800, env=env, cwd=REPO)
        out = p.stdout + p.stderr
    except subprocess.TimeoutExpired as e:
        subprocess.run(["labctl", "stop", lab_id], capture_output=True)
        return "TIMEOUT", [], str(e)[-800:]
    # test-labs matches by prefix (inet-session-hardening also runs inet-session-hardening-frr): use this lab's own line
    return parse_results(out).get(lab_id, ("?", [], ([l for l in out.splitlines() if l.strip()][-1:] or ["?"])[0]))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--module", required=True)
    ap.add_argument("labs", nargs="+", help="lab ids, or prefixes ending in '-'")
    ap.add_argument("--stdout", action="store_true", help="print the report instead of writing reviews/ (agents' self-check)")
    ap.add_argument("--lock", type=Path, default=REPO / ".run" / "review.lock",
                    help="lock file live reviews queue on (default .run/review.lock; another path lets a "
                         "worktree copy run without root's .run/)")
    a = ap.parse_args()
    if not a.stdout:
        REVIEWS.mkdir(exist_ok=True)
    if os.environ.get("NO_TEST"):        # static checks deploy nothing: no need to queue behind live reviews
        return run(a.module, lab_ids(a.labs), a.stdout)
    a.lock.parent.mkdir(parents=True, exist_ok=True)
    with open(a.lock, "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)     # one live review at a time
        run(a.module, lab_ids(a.labs), a.stdout)


def run(module: str, ids: list[str], to_stdout: bool = False):
    glossary = yaml.safe_load((REPO / "labctl/ui/glossary.yaml").read_text()) or {}
    started = time.strftime("%Y-%m-%d %H:%M")
    rows, details = [], []
    for lab_id in ids:
        s = static(lab_id, glossary)
        if os.environ.get("NO_TEST"):
            verdict, fails, tail = "skipped", [], ""
        elif not s["errors"] and core.find_lab(lab_id).reading:
            verdict, fails, tail = "reading", [], ""      # a reading lesson: nothing to deploy (ICD §2.2)
        elif s["errors"] and any("does not load" in e or "README.md (the workbook) is missing" in e for e in s["errors"]):
            verdict, fails, tail = "not run", [], "lab is incomplete"
        else:
            lab = core.find_lab(lab_id)
            if lab.series:
                if lab_id not in SERIES_RESULTS:
                    accept_series(lab.series["id"])
                verdict, fails, tail = SERIES_RESULTS.get(lab_id, ("not run", [], "the series stopped before this lab"))
            else:
                verdict, fails, tail = accept(lab_id)
        ok = verdict in ("OK", "skipped", "reading") and not s["errors"]
        rows.append(f"| {'✅' if ok else '❌'} | `{lab_id}` | {verdict} | {len(s['errors'])} | {len(s['warnings'])} |")
        d = [f"### `{lab_id}`", ""]
        d.append(", ".join(f"{k}: {v}" for k, v in s["facts"].items()) or "—")
        d.append("")
        if verdict not in ("OK", "skipped", "reading"):
            d.append(f"**Acceptance test:** {tail}")
            d += [f"- check: {x}" if x.endswith("(passed before the solution)") else f"- failing check: {x}" for x in fails]
            d.append("")
        if s["errors"]:
            d.append("**Validate errors** (must fix):")
            d += [f"- {e}" for e in s["errors"][:25]]
            d.append("")
        if s["warnings"]:
            d.append("**Review notes:**")
            d += [f"- {x}" for x in s["warnings"]]
            d.append("")
        details.append("\n".join(d))
    passed = sum(r.startswith("| ✅") for r in rows)
    report = "\n".join([
        f"# Review: {module}",
        "",
        f"{started} · {passed}/{len(ids)} labs pass validate" + ("" if os.environ.get("NO_TEST") else " and the acceptance test") + ".",
        "",
        "✅ means `labctl validate` is clean and the acceptance test (fail before, pass after the "
        "solution) passed. Review notes are things to check by eye; they don't fail a lab.",
        "",
        "| | lab | acceptance test | validate errors | review notes |",
        "|---|---|---|---|---|",
        *rows,
        "",
        "## Details",
        "",
        *details,
    ]) + "\n"
    if to_stdout:
        print(report)
        return
    name = f"{module}-{time.strftime('%Y%m%d-%H%M')}.md"
    (REVIEWS / name).write_text(report)
    with open(REVIEWS / "INDEX.md", "a") as idx:
        idx.write(f"- {started} [{module}]({name}): {passed}/{len(ids)} pass\n")
    print(f"wrote reviews/{name}: {passed}/{len(ids)} pass")


if __name__ == "__main__":
    main()
