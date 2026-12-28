"""V4 Flow logs tab (labctl/pyite/tabs/cloud_flowlogs.py) on real output: cloud-inspection-path captured with
labctl/tests/fixtures/tabs/cloud_flowlogs/capture-script.txt (the commands the provider runs), in three states of
the flow-logs step: Task 2 (a security group refuses SSH), Task 3 (the network ACL refuses ping's answers) and
solved (the network ACL allows them). `cloudsync flowlogs-rules` gives each record with the NFLOG prefixes the flow
log reader recorded for it (the rule that decided); `cloudsync flowlogs` the records alone (the derived fallback)."""
import json
import os
import re
import subprocess
from pathlib import Path
from types import SimpleNamespace

import pytest

from pyite import core, tabs
from pyite.tabs import _cloud
from pyite.tabs import cloud_flowlogs as fl

HERE = Path(__file__).parent / "fixtures" / "tabs" / "cloud_flowlogs"
CAPTURE, START, ANSWERS = HERE / "capture.txt", HERE / "capture-start.txt", HERE / "ui-answers.json"


def sections(path: Path = CAPTURE) -> dict[str, dict[tuple[str, str], str]]:
    """{section title: {(node, command): output}} from the capture."""
    out, sec, key, buf = {}, "", None, []

    def flush():
        if key:
            out.setdefault(sec, {})[key] = "\n".join(buf).strip("\n") + "\n"
    for ln in path.read_text().splitlines():
        m = re.match(r"^### (\S+) \(shell\): (.*)$", ln)
        if m:
            flush()
            key, buf = (m.group(1), m.group(2)), []
            continue
        if ln.startswith("## ") and not ln.startswith("### "):
            flush()
            key, buf, sec = None, [], ln[3:]
            continue
        if key:
            buf.append(ln)
    flush()
    return out


S = sections()


def sec(prefix: str) -> dict:
    (title,) = [t for t in S if t.startswith(prefix)]
    return S[title]


def out(s: dict, node: str, cmd_start: str) -> str:
    (v,) = [v for (n, c), v in s.items() if n == node and c.startswith(cmd_start)]
    return v


FL = "cloud-inspection-path-flow-logs"
PART2, PART3, SOLVED = sec(f"{FL} (tasks 1..2"), sec(f"{FL} (tasks 1..3"), sec(f"{FL} (solved")
HUB = sec("cloud-inspection-path-inspection-hub (solved")
(BEFORE,) = sections(START).values()   # the flow-logs step before Task 1: no flow log yet


def recs(s):
    return fl.parse_records(out(s, "api", "cloudsync flowlogs flow-web1"))[0]


def rrecs(s):
    return fl.parse_rule_records(out(s, "api", "cloudsync flowlogs-rules flow-web1"))


def cmap(s):
    return json.loads(out(s, "api", "cloudsync export"))


def router(s):
    return fl.parse_router(out(s, "wrouter", "cat /etc/pyite/flowlog.json"))


# ---------------------------------------------------------------- parsing
def test_listing_names_the_flow_log_and_its_group():
    (f,) = fl.parse_listing(PART2[("api", fl.LIST)])
    assert f["id"].startswith("fl-") and f["name"] == "flow-web1" and f["records"] > 0
    assert f["destination"] == {"type": "cloud-watch-logs", "group": "flow-web"}


def test_records_are_aws_version_2_fields_in_order():
    rs = recs(PART2)
    assert rs and all(list(r) == fl.V2 for r in rs)
    assert all(r["version"] == "2" and r["log-status"] == "OK" for r in rs)
    assert {r["action"] for r in rs} == {"ACCEPT", "REJECT"}
    assert fl.parse_records('{"error": "no records for x yet"}') == ([], "no records for x yet")


def test_router_window_ports_and_drop_counters():
    r = router(PART3)
    assert r["window"] == 10
    assert any(e.startswith("eni-") for e in r["ports"].values())
    assert any(k.startswith("nacl:") and k.endswith(":out:*") and v > 0 for k, v in r["drops"].items())
    assert any(re.fullmatch(r"\S+_in", k) for k in r["drops"])       # the security group drop of web1's port


# ---------------------------------------------------------------- the rule that decided
def _one(s, **want):
    for r in recs(s):
        if all(r[k] == v for k, v in want.items()):
            return r
    raise AssertionError(f"no record {want}")


def test_ssh_reject_is_the_security_group_before_the_network_acl():
    r = _one(PART2, dstport="22", action="REJECT")
    short, detail = fl.decide(r, cmap(PART2), router(PART2)["drops"])
    assert short.startswith("security group: no inbound rule"), short
    assert "drops it" in detail and "counted" in detail


def test_web_request_accepted_by_the_security_group_rule():
    r = _one(PART2, dstport="80", action="ACCEPT", srcaddr="203.0.113.10")
    short, _ = fl.decide(r, cmap(PART2), router(PART2)["drops"])
    assert "security group" in short and "inbound" in short and "TCP 80" in short, short


def test_ssh_after_the_network_acl_is_its_inbound_star_rule():
    r = [x for x in recs(PART3) if x["dstport"] == "22" and x["action"] == "REJECT"][-1]   # the newest
    short, detail = fl.decide(r, cmap(PART3), router(PART3)["drops"])
    assert short.startswith("network ACL acl-") and "inbound rule * deny" in short, short


def test_older_ssh_records_exceed_the_new_drop_rules_counter():
    # three SSH attempts were refused by the security group before the network ACL existed, one after: the ACL's
    # drop rule has counted only that one attempt's packets, so the older records are flagged
    rows, _ = fl.rows(recs(PART3), cmap(PART3), router(PART3)["drops"], action="REJECT")
    ssh = [r for r in rows if r["cells"]["dstport"] == "22"]
    assert len(ssh) >= 2
    assert "older than the router's current rules" not in ssh[0]["detail"]
    assert all("older than the router's current rules" in r["detail"] for r in ssh[1:])
    assert all(r["cells"]["decided"].endswith("(now; see detail)") for r in ssh[1:])


def test_pings_answer_rejected_by_the_network_acl_star_rule():
    r = _one(PART3, protocol="1", action="REJECT", srcaddr="10.30.1.10")
    short, detail = fl.decide(r, cmap(PART3), router(PART3)["drops"])
    assert short.startswith("network ACL acl-") and "outbound rule * deny" in short, short
    assert "has counted" in detail


def test_pings_answer_accepted_once_the_rule_is_added():
    r = _one(SOLVED, protocol="1", action="ACCEPT", srcaddr="10.30.1.10")
    short, _ = fl.decide(r, cmap(SOLVED), router(SOLVED)["drops"])
    assert "outbound rule 120 allow" in short, short


def test_an_old_record_under_new_rules_says_so():
    # Task 3's REJECT record of ping's answer, read after the fix: today's rules allow it
    r = _one(SOLVED, protocol="1", action="REJECT", srcaddr="10.30.1.10")
    short, detail = fl.decide(r, cmap(SOLVED), router(SOLVED)["drops"])
    assert "changed after this record" in detail, (short, detail)


def test_label_matching():
    assert fl.nacl_matches("TCP 1024-65535 0.0.0.0/0", "203.0.113.10", 6, 40000)
    assert not fl.nacl_matches("TCP 1024-65535 0.0.0.0/0", "203.0.113.10", 6, 22)
    assert not fl.nacl_matches("TCP 80 10.40.0.0/16", "203.0.113.10", 6, 80)
    assert fl.nacl_matches("all", "203.0.113.10", 1, 0)
    assert fl.sg_matches({"label": "all traffic", "peer": "0.0.0.0/0"}, "1.2.3.4", 17, 53, {})
    assert fl.sg_matches({"label": "TCP 80", "peer": "sg-1"}, "10.0.0.5", 6, 80, {"sg-1": ["10.0.0.5"]})
    assert fl.sg_matches({"label": "TCP 80", "peer": "pl-1"}, "10.0.0.5", 6, 80, {}) is None


# ---------------------------------------------------------------- rows and the whole query
def test_rows_newest_first_filtered_and_bounded():
    rs = recs(PART3)
    rows, n = fl.rows(rs, cmap(PART3), router(PART3)["drops"], action="REJECT", limit=2)
    assert n == sum(r["action"] == "REJECT" for r in rs) and len(rows) == min(2, n)
    assert int(rows[0]["cells"]["end"]) >= int(rows[-1]["cells"]["end"])
    assert all(r["tone"] == "bad" and r["cells"]["action"] == "REJECT" for r in rows)
    assert [c["id"] for c in fl.columns(rs)] == fl.V2 + ["decided"]


def fake_lab():
    return SimpleNamespace(id="cloud-inspection-path-flow-logs", data={"views": [{"tabs": ["cloud-flowlogs"]}]},
                           nodes={n: {} for n in ("api", "wrouter", "inet", "web1")})


def replay(monkeypatch, s, rules=True):
    ran = []

    def run(lab, node, cmd, via=None, timeout=60):
        ran.append((node, cmd))
        if cmd == _cloud.EXPORT:
            cmd = "cloudsync export"
        if node == "api" and cmd.startswith("cloudsync flowlogs ") and cmd != fl.LIST:
            cmd = "cloudsync flowlogs flow-web1 | tail -n 2000"   # the capture named the flow log by its Name tag
        if node == "api" and cmd.startswith(fl.RULES + " "):
            if not rules:                       # an older cloudsync: its usage (`| tail` keeps the exit code 0)
                return subprocess.CompletedProcess(cmd, 0, "cloudsync: make the lab's nodes do what the cloud's API "
                                                   "(moto) says.\n", "")
            cmd = "cloudsync flowlogs-rules flow-web1 | tail -n 2000"
        for (n, c), v in s.items():
            if n == node and c == cmd:
                return subprocess.CompletedProcess(cmd, 0, v, "")
        return subprocess.CompletedProcess(cmd, 1, "", f"not captured: {node}: {cmd}")
    _cloud._cache.clear()
    monkeypatch.setattr(core, "run", run)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    return ran


def test_query_end_to_end(monkeypatch):
    ran = replay(monkeypatch, PART3)
    L = fake_lab()
    (t,) = tabs.listing(L)
    f = {x["id"]: x for x in t["form"]}
    assert f["flowlog"]["default"].startswith("fl-") and "flow-web1" in f["flowlog"]["choices"][0][1]
    eni = next(c[0] for c in f["eni"]["choices"] if c[0] and "web1" in c[1])
    d = tabs.answer(L, "cloud-flowlogs", {"flowlog": f["flowlog"]["default"], "eni": eni})
    assert [c["id"] for c in d["columns"]] == fl.V2 + ["decided"]
    assert d["rows"] and all(r["cells"]["interface-id"] == eni for r in d["rows"])
    assert any("network ACL" in r["cells"]["decided"] for r in d["rows"])
    assert any("every 10 s" in n for n in d["notes"]) and any("not part of the record" in n for n in d["notes"])
    assert ("wrouter", fl.ROUTER) in ran


# ---------------------------------------------------------------- the rule the reader recorded
def test_rule_records_are_the_same_records_with_their_prefixes():
    for s in (PART2, PART3, SOLVED):
        rr = rrecs(s)
        assert [{k: v for k, v in r.items() if k != "_rules"} for r in rr] == recs(s)[-len(rr):]
        assert all(r["_rules"] for r in rr)
        assert all(set(r["_rules"]) == {"acc"} for r in rr if r["action"] == "ACCEPT")
        assert all("acc" not in r["_rules"] for r in rr if r["action"] == "REJECT")
    assert fl.parse_rule_records(out(PART2, "api", "cloudsync flowlogs flow-web1")) is None


def test_ssh_records_say_which_check_dropped_each_one():
    # Task 2's SSH attempts met the security group (no inbound rule for TCP 22); after Task 3 the network ACL's
    # inbound * rule drops SSH before the security groups run: recorded, so the older records keep their own rule
    rows, _ = fl.rows(rrecs(PART3), cmap(PART3), router(PART3)["drops"], action="REJECT")
    ssh = [r for r in rows if r["cells"]["dstport"] == "22"]
    assert len(ssh) >= 2 and all(r["cells"]["how"] == "recorded" for r in ssh)
    assert ssh[0]["cells"]["decided"].startswith("network ACL acl-") and "inbound rule * deny" in ssh[0]["cells"]["decided"]
    sg = [r for r in ssh[1:] if r["cells"]["decided"].startswith("security group: no inbound rule allows it")]
    assert sg and all("checked: " in r["cells"]["decided"] and "(sg-" in r["cells"]["decided"] for r in sg)
    assert all("chain eth1_in dropped it" in r["detail"] and "sg:eth1:in" in r["detail"] for r in sg)
    assert not any("now; see detail" in r["cells"]["decided"] for r in ssh)


def test_pings_answer_recorded_as_the_network_acl_outbound_star_rule():
    r = next(x for x in reversed(rrecs(PART3)) if x["protocol"] == "1" and x["action"] == "REJECT")
    short, detail = fl.recorded(r, cmap(PART3), router(PART3)["drops"])
    assert short.startswith("network ACL acl-") and short.endswith("outbound rule * deny"), short
    assert "no numbered entry matches" in detail and "has counted" in detail


def test_accepts_keep_a_derived_allowing_rule():
    rows, _ = fl.rows(rrecs(SOLVED), cmap(SOLVED), router(SOLVED)["drops"], action="ACCEPT")
    assert rows and all(r["cells"]["how"] == "derived" for r in rows)
    assert all(r["detail"].startswith("Recorded: every check on this interface's side let") for r in rows)


def test_query_reads_the_recorded_rules(monkeypatch):
    ran = replay(monkeypatch, PART3)
    d = tabs.answer(fake_lab(), "cloud-flowlogs", {"action": "REJECT"})
    assert d["rows"] and all(r["cells"]["how"] == "recorded" for r in d["rows"])
    assert any(c.startswith(fl.RULES) for c in d["source"]) and not any(
        c.startswith("cloudsync flowlogs fl-") for c in d["source"])
    assert any(n for n in d["notes"] if '"recorded"' in n)


def test_an_older_cloudsync_falls_back_to_the_derived_rule(monkeypatch):
    replay(monkeypatch, PART3, rules=False)
    d = tabs.answer(fake_lab(), "cloud-flowlogs", {"action": "REJECT"})
    assert d["rows"] and all(r["cells"]["how"] == "derived" for r in d["rows"])
    assert any(c.startswith("cloudsync flowlogs fl-") for c in d["source"])


def test_query_unknown_flow_log_is_a_tab_error(monkeypatch):
    replay(monkeypatch, PART2)
    with pytest.raises(tabs.TabError):
        tabs.answer(fake_lab(), "cloud-flowlogs", {"flowlog": "fl-nope"})


def test_before_any_flow_log_the_tab_says_how_to_get_records(monkeypatch):
    assert fl.parse_listing(BEFORE[("api", fl.LIST)]) == []
    replay(monkeypatch, BEFORE)
    d = tabs.answer(fake_lab(), "cloud-flowlogs", {})
    assert d["rows"] == [] and "aws_flow_log" in d["empty"]


def test_inspection_hub_still_shows_the_flow_log(monkeypatch):
    replay(monkeypatch, HUB)
    d = tabs.answer(fake_lab(), "cloud-flowlogs", {})
    assert d["rows"] and len(d["rows"]) <= fl.LIMIT


def ui_answers(monkeypatch) -> dict:
    """What the UI spec stands in: the provider's real answers on the Task 3 capture (time stamp dropped)."""
    replay(monkeypatch, PART3)
    L = fake_lab()
    (t,) = tabs.listing(L)
    out = {"tabs": [t]}
    for k, params in (("all", {}), ("reject", {"action": "REJECT"})):
        d = tabs.answer(L, "cloud-flowlogs", params)
        d.pop("t", None)
        out[k] = d
    return out


def test_ui_answers_are_current(monkeypatch):
    got = ui_answers(monkeypatch)
    if os.environ.get("PYITE_WRITE_FIXTURES"):
        ANSWERS.write_text(json.dumps(got, indent=1, default=list) + "\n")
    assert json.loads(ANSWERS.read_text()) == json.loads(json.dumps(got, default=list))
