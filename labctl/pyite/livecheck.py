"""Play a lab's ▶ Live cards in a lab test (Gitea #1492, scripts/test-labs.py --live).

A Live card (WORKBOOK_ICD §6.1, `live:` in a `show` block) captures on one link and animates every
packet that matches its `filter` and `match`. Nothing but a learner pressing ▶ Live shows whether such
a packet ever crosses that link. This module does what the learner does, card by card:

1. puts the lab in the card's state: the tasks done by the time the card is read (`state()`);
2. starts the capture the UI's card starts: tshark with `-T ek` on `live.link` in the node's network
   namespace, a preset name in `filter` resolved to its BPF (protocols.py), each packet turned into
   pdu.py's line, `match` tested case-insensitively on its info and protocol, as app.js does;
3. runs the lab tests the card's text names ("Run Upload from pc (10 s) and Phone pings server"), all
   at once, as a learner starts them from the Tests panel; a card that names none watches the lab's own
   traffic (Hellos, keepalives, health checks), and a card whose state comes from a task captures while
   that task's solution is applied, which is when OPENs and UPDATEs cross;
4. passes once one packet matches.

A card's state: `live.after: N` if the card gives it (0 is the lab's start); else "after Task N" in its
text; else "in Task N" or "when you run Task N" (N: it captures while that task is applied); else
"before Task N" (N-1); else the number of `**Task N.**` paragraphs above it, since a card sits
before the task it illustrates. A card with `live.test: false` is not played (traffic no test can make,
such as a hash-dependent path); it is listed as skipped.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import threading
import time
from dataclasses import dataclass, field

import yaml

from . import core, pdu, priv, protocols
from .vblocks import workbook_of

# How long a card with no test watches for its packets: a BGP keepalive comes every 60 s by default. A card
# stops at its first matching packet, so only a failing card waits this long.
SECONDS = int(os.environ.get("LIVE_SECONDS", "65"))
TEST_TIMEOUT = 90                                       # a named test's own limit, as for a defense test re-run
START = 2.0                                             # tshark's start-up before traffic is sent
# After a card's tests end, how long it still watches: a packet can come seconds later through a pipeline
# (an alert, then a log line forwarded by rsyslog's imfile). A card stops at its first match.
TAIL = int(os.environ.get("LIVE_TAIL", "15"))

TASK_PARA = re.compile(r"\*\*Task (\d+)\.\*\*")
AFTER = re.compile(r"\bafter Task (\d+)", re.I)
BEFORE = re.compile(r"\bbefore Task (\d+)", re.I)
DURING = re.compile(r"\b(?:in|during|when you (?:run|do)) Task (\d+)", re.I)


@dataclass
class Card:
    title: str
    link: str
    bpf: str
    match: str
    text: str
    state: int
    tests: list[dict] = field(default_factory=list)
    skip: bool = False


def state(sb: dict, tasks_above: int) -> int:
    """The tasks done when the card is played (module docstring)."""
    live = sb.get("live") or {}
    if isinstance(live.get("after"), int):
        return live["after"]
    text = str(sb.get("text") or "")
    if (a := AFTER.findall(text)):
        return max(int(n) for n in a)
    if (d := DURING.findall(text)):      # "watch for real in Task 2": capture while Task 2 is applied
        return max(int(n) for n in d)
    if (b := BEFORE.findall(text)):
        return max(0, min(int(n) for n in b) - 1)
    return tasks_above


def named_tests(text: str, tests: list[dict]) -> list[dict]:
    """The lab tests a card's text names, longest name first so "Upload from pc, marked EF (10 s)" does not
    also start "Upload from pc (10 s)" when only the first is named."""
    low, out = text.lower(), []
    for t in sorted(tests, key=lambda t: -len(str(t.get("name", "")))):
        name = str(t.get("name", "")).lower()
        if name and name in low:
            out.append(t)
            low = low.replace(name, " ")
    return out


def cards(lab: core.Lab) -> list[Card]:
    """The lab's Live cards in workbook order."""
    text, out = workbook_of(lab), []
    if text is None:
        return []
    tests = lab.data.get("tests") or []
    for m in core.FENCE_RE.finditer(text):
        if m.group(1).strip().split()[:1] != ["show"]:
            continue
        try:
            sb = yaml.safe_load(m.group(2))
        except yaml.YAMLError:
            continue          # labctl validate reports it
        live = sb.get("live") if isinstance(sb, dict) else None
        if not isinstance(live, dict) or not live.get("link"):
            continue
        card_text = str(sb.get("text") or "")
        out.append(Card(title=str(sb.get("title") or "(untitled)"), link=str(live["link"]),
                        bpf=protocols.resolve(str(live.get("filter") or "")), match=str(live.get("match") or ""),
                        text=card_text, state=state(sb, len(TASK_PARA.findall(text[:m.start()]))),
                        tests=named_tests(card_text, tests), skip=live.get("test") is False))
    return out


class Capture:
    """One card's capture: tshark -T ek on its link, read on a thread, matching packets counted."""

    def __init__(self, lab: core.Lab, card: Card):
        self.card, self.packets, self.matched, self.first = card, 0, 0, ""
        self.error = ""
        node, _, iface = card.link.partition(":")
        rx = re.compile(card.match, re.I) if card.match else None
        try:
            p = core.pid(lab, node)
            mac = pdu.iface_mac(p, iface)
            self.proc = priv.capture_open(lab, node, iface, "pdu", bpf=card.bpf,
                                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        except (core.LabError, OSError, re.error) as e:
            self.proc, self.error = None, str(e)
            return
        self.done = threading.Event()

        def read():
            for raw in self.proc.stdout:
                ln = pdu.line(raw, mac)
                if not ln:
                    continue
                o = json.loads(ln)
                self.packets += 1
                said = f"{o.get('info') or ''} {o.get('proto') or ''}"
                if rx is None or rx.search(said):
                    self.matched += 1
                    if not self.first:
                        self.first = f"{o.get('src') or '?'} → {o.get('dst') or '?'} {said.strip()}"[:120]
                    self.done.set()
            self.done.set()
        self.reader = threading.Thread(target=read, daemon=True)
        self.reader.start()

    def wait(self, until: float) -> None:
        """Until a packet matches or the clock reaches `until`."""
        if self.proc is not None:
            self.done.wait(max(0.0, until - time.monotonic()))

    def stop(self) -> None:
        if self.proc is None:
            return
        if self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        self.reader.join(timeout=5)
        if self.proc.returncode not in (0, -15, None) and not self.packets:
            err = self.proc.stderr.read().decode(errors="replace").strip()
            self.error = err.splitlines()[-1] if err else f"tshark exited {self.proc.returncode}"


def run_tests(lab: core.Lab, tests: list[dict]) -> list[str]:
    """Run the named tests at once (a learner starts them together); a line per test that failed to run."""
    errs: list[str] = []

    def one(t):
        try:
            r = core.run(lab, t["node"], t["cmd"], via="sh", timeout=int(t.get("timeout", TEST_TIMEOUT)))
            if r.returncode:
                errs.append(f"test '{t['name']}' exited {r.returncode}")
        except (core.LabError, subprocess.TimeoutExpired) as e:
            errs.append(f"test '{t['name']}': {e}")
    threads = [threading.Thread(target=one, args=(t,)) for t in tests]
    for th in threads:
        th.start()
    for th in threads:
        th.join()
    return errs


def result(cap: Capture, card: Card, notes: list[str]) -> dict:
    ok = cap.matched > 0
    what = f"{cap.matched} matching of {cap.packets} packets" if not cap.error else f"no capture: {cap.error}"
    return {"ok": ok, "title": card.title, "link": card.link, "state": card.state, "detail": what,
            "first": cap.first, "tests": [t["name"] for t in card.tests], "notes": notes,
            "filter": card.bpf, "match": card.match}


def play(lab: core.Lab, card: Card) -> dict:
    """A card that names tests: capture, run them, watch up to TAIL seconds after they end."""
    cap = Capture(lab, card)
    time.sleep(START)
    notes = run_tests(lab, card.tests) if card.tests else []
    cap.wait(time.monotonic() + (TAIL if card.tests else SECONDS))
    cap.stop()
    return result(cap, card, notes)


def play_while(lab: core.Lab, passive: list[Card], apply) -> tuple[list[dict], bool]:
    """Cards that name no test, captured while `apply()` changes the lab (a task's solution), then for
    up to SECONDS after it. Returns their results and what apply() returned."""
    caps = [Capture(lab, c) for c in passive]
    if caps:
        time.sleep(START)
    ok = apply()
    end = time.monotonic() + SECONDS
    for cap in caps:
        cap.wait(end)
    for cap in caps:
        cap.stop()
    return [result(cap, c, []) for cap, c in zip(caps, passive)], ok


def stages(lab: core.Lab, live: list[Card]) -> list[tuple[int | None, list[Card]]]:
    """The cards to play, grouped by the solution step that brings their state, in order: (0, cards) for
    the start, then (task N, cards) per solution/task<N>/ step, or (None, cards) for a whole solution. A
    state between two steps plays after the earlier one; one past the last step plays after the last."""
    steps = sorted(core.solution_tasks(lab)) or [None]
    groups: dict[int | None, list[Card]] = {0: [], **{s: [] for s in steps}}
    for c in live:
        if c.skip:
            continue
        if c.state <= 0:
            groups[0].append(c)
        elif steps == [None]:
            groups[None].append(c)
        else:
            groups[max([s for s in steps if s <= c.state], default=0)].append(c)
    return list(groups.items())


def show(results: list[dict], skipped: list[Card]) -> None:
    """As test-labs.py prints checks: LIVE-PASS / LIVE-FAIL per card, why under a failure."""
    for r in results:
        after = f"after Task {r['state']}" if r["state"] else "at the start"
        print(f"  {'LIVE-PASS' if r['ok'] else 'LIVE-FAIL'}  [{r['link']}] {r['title']}  ({after})")
        if r["ok"]:
            continue
        print(f"        {r['detail']}; filter {r['filter'] or '(none)'!r}, match {r['match'] or '(any)'!r}")
        print(f"        traffic: {', '.join(r['tests']) or 'none named: the lab’s own'}")
        for n in r["notes"]:
            print(f"        {n}")
    for c in skipped:
        print(f"  LIVE-SKIP  [{c.link}] {c.title}  (live.test: false)")
