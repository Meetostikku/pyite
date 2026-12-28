"""The API to data plane tab (labctl/pyite/tabs/cloud_api.py, V7): one tofu apply as a ladder, on a real capture of
cloud-design-zones-availability-zones solved (fixtures/tabs/cloud_api/capture.txt, made with capture-script.txt):
the Runs lever's apply on ctl (b-private's default route moves to zone a's NAT gateway: one ReplaceRoute, one changed
item on vrouter), with the tofu wrapper's switch on for that one run (PYITE_TOFU_LOG=1), then the commands the
provider runs. The agents log milliseconds; agent-log-seconds.txt is an older agent's real log (whole seconds, the
round-1 capture of Dec 25) for the older form.

The end-to-end tests replay the capture through core.run: once with the provider log (the switch on), once without
it (the switch off, the image's default), when the calls come from OpenTofu's state.

    PYITE_UPDATE_FIXTURES=1 pytest labctl/tests/test_tab_cloud_api.py   rewrites answer.json and tabs.json, which
    the UI spec (scripts/ui-tests/tests/viewer-tab-api.spec.mjs) serves
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

from pyite import core, tabs
from pyite.tabs import _cloud
from pyite.tabs import cloud_api as ca

FIX = Path(__file__).parent / "fixtures/tabs/cloud_api"
LAB = "cloud-design-zones-availability-zones"
REPO = Path(__file__).resolve().parents[2]


def sections() -> dict[tuple[str, str], str]:
    """The capture's outputs by (node, command)."""
    out, key, buf = {}, None, []
    for line in (FIX / "capture.txt").read_text().splitlines():
        m = re.match(r"^### (\S+) \(shell\): (.*)$", line)
        if m or line.startswith("@@CAPTURE-END"):
            if key:
                out[key] = "\n".join(buf).rstrip("\n") + "\n"
            key, buf = ((m.group(1), m.group(2)) if m else None), []
            continue
        if key:
            buf.append(line)
    return out


CAP = sections()
# the provider log command as this capture ran it: its read filter missed a quoted service name
# (rpc.method="Elastic Load Balancing v2/Describe…"), fixed since; the Python side drops reads too
TFLOG_RAN = next(c for n, c in CAP if n == "ctl" and c.startswith(f"f={ca.TF_LOG};"))


@pytest.fixture(autouse=True)
def fresh():
    _cloud._cache.clear()
    ca._tf_cache.clear()
    yield
    _cloud._cache.clear()
    ca._tf_cache.clear()


def events():
    return ca.parse_events(CAP[("api", ca.EVENTS)])


def node(n):
    return CAP[(n, ca.NODE)]


# ---------------------------------------------------------------- parsing
def test_events_group_into_applies_newest_first():
    groups = ca.applies(events())
    # the lever's apply (vrouter only), Task 5's NAT gateways, two load balancer steps
    assert [sorted(g["nodes"]) for g in groups[:4]] == [["vrouter"], ["igw", "vrouter", "za", "zb"], ["lb"], ["lb"]]
    g = groups[0]
    assert g["nodes"] == {"vrouter": [7]}
    assert [(f["node"], f["generation"]) for f in g["fetches"]] == [("vrouter", 7)]
    vr = g["passes"][0]["nodes"][0]
    assert ([i["id"] for i in vr["added"]], [i["id"] for i in vr["changed"]], vr["removed"]) == (
        [], ["route table 105 0.0.0.0/0"], [])


def test_journal_fallback_says_which_nodes_changed():
    passes = ca.parse_journal(CAP[("api", ca.JOURNAL)])
    assert [[(n["node"], n["generation"]) for n in p["nodes"]] for p in passes][-1] == [("vrouter", 7)]
    assert [sorted(g["nodes"]) for g in ca.applies(passes)][0] == ["vrouter"]


def test_agent_log_milliseconds():
    log, rules, routes = ca.split_node(node("vrouter"))
    blocks = ca.parse_agent_log(log)
    assert [(b["generation"], b["total"], len(b["steps"])) for b in blocks][-2:] == [(6, 29, 16), (7, 29, 2)]
    assert all(b["ms"] and all(s["ms"] for s in b["steps"]) for b in blocks)
    undo, apply = blocks[-1]["steps"]
    assert (undo["verb"], undo["id"], apply["verb"]) == ("undo", "route table 105 0.0.0.0/0", "apply")
    assert undo["why"] == "rtb-790c90819e47ff963 (rt-private-b) route 0.0.0.0/0"
    assert (undo["t"], apply["t"]) == (pytest.approx(1798269497.214), pytest.approx(1798269497.217))
    assert "default via 10.32.240.20 dev eth1.240 table rt-private-b onlink" in routes


def test_agent_log_whole_seconds_of_an_older_agent():
    text = (FIX / "agent-log-seconds.txt").read_text().split("\n", 1)[1]
    blocks = ca.parse_agent_log(ca.split_node(text)[0])
    assert [(b["generation"], b["total"], len(b["steps"]), b["ms"]) for b in blocks] == [(1, 10, 10, False),
                                                                                         (2, 13, 3, False)]
    assert blocks[1]["t"] == 1798241051 and not any(s["ms"] for s in blocks[1]["steps"])


def test_agent_writes_milliseconds_the_tab_reads(tmp_path):
    import importlib.machinery
    import importlib.util
    path = str(REPO / "images/auto/cloudsync/pyite-cloudsync-agent")
    spec = importlib.util.spec_from_loader("agent", importlib.machinery.SourceFileLoader("agent", path))
    agent = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(agent)
    agent.LOG = str(tmp_path / "cloudsync.log")
    agent.log("generation 3: 1 items")
    agent.run_all(["true"], "apply", {"id": "route table 105 0.0.0.0/0", "why": "rtb-1 route 0.0.0.0/0"})
    text = open(agent.LOG).read()
    assert re.match(r"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} generation 3: 1 items$", text.splitlines()[0])
    # the labs' greps and tails read a line as before: date, time, then the message
    assert text.splitlines()[1].split(" ", 2)[2] == "apply route table 105 0.0.0.0/0  (rtb-1 route 0.0.0.0/0)"
    b = ca.parse_agent_log(text)
    assert b[0]["ms"] and b[0]["steps"][0]["id"] == "route table 105 0.0.0.0/0"


def test_kernel_lines_for_a_changed_route():
    log, rules, routes = ca.split_node(node("vrouter"))
    g = ca.applies(events())[0]
    item = g["passes"][0]["nodes"][0]["changed"][0]
    assert item["apply"] == ["ip route replace 0.0.0.0/0 via 10.32.240.20 dev eth1.240 onlink table 105"]
    # table 105's name comes from the agent's earlier "table 105 rt-private-b" item, not from this apply
    names = ca.table_names([s for b in ca.parse_agent_log(log) for s in b["steps"]])
    assert names["105"] == "rt-private-b"
    assert ca.kernel_lines(item["apply"], rules, routes, names) == [
        "default via 10.32.240.20 dev eth1.240 table rt-private-b onlink"]
    assert ca.kernel_lines(item["apply"], rules, routes, {}) == []


def test_state_diff_cannot_tell_a_refresh():
    st = ca.parse_stat(CAP[("ctl", ca.STAT)])
    assert st["terraform.tfstate"] == (1798269493.557811, 81163)
    cur, _, old = CAP[("ctl", ca.STATES)].partition("#PYITE-BACKUP#")
    diff = ca.state_diff(cur, old)
    # one real change (the route), and four the refresh read back (the EIPs' associations, the tables' routes)
    assert [(d["action"], d["address"]) for d in diff] == [
        ("update", 'aws_eip.nat["a"]'), ("update", 'aws_eip.nat["b"]'), ("update", 'aws_route.private_default["b"]'),
        ("update", 'aws_route_table.private["a"]'), ("update", 'aws_route_table.private["b"]')]


def test_tflog_parser_on_real_entries():
    calls = ca.parse_tflog(CAP[("ctl", TFLOG_RAN)])
    writes = [(c["op"], c["sent"], c["status"], c["ms"]) for c in calls if not c["op"].startswith(ca.READS)]
    assert writes == [("ReplaceRoute", True, "", ""), ("ReplaceRoute", False, "200", "13")]
    sent = next(c for c in calls if c["op"] == "ReplaceRoute" and c["sent"])
    assert sent["params"] == [["DestinationCidrBlock", "0.0.0.0/0"], ["NatGatewayId", "nat-6b52ebf8986050590"],
                              ["RouteTableId", "rtb-790c90819e47ff963"]]
    assert (sent["service"], sent["resource"]) == ("EC2", "aws_route")
    assert sent["t"] == pytest.approx(ca.iso_epoch("2026-12-26T07:18:13.361", "Z"))


def test_tflog_command_drops_quoted_reads(tmp_path):
    # the captured entries (one per line already) as a log file: today's command keeps only the two write entries
    f = tmp_path / "tofu.log"
    f.write_text(CAP[("ctl", TFLOG_RAN)])
    out = subprocess.run(["bash", "-c", ca.TFLOG.replace(ca.TF_LOG, str(f))], capture_output=True, text=True).stdout
    assert len(CAP[("ctl", TFLOG_RAN)].splitlines()) == 26
    assert [(c["op"], c["sent"]) for c in ca.parse_tflog(out)] == [("ReplaceRoute", True), ("ReplaceRoute", False)]


SCRUB = REPO / "images/auto/tofu-scrub"


def scrub(text: str) -> str:
    return subprocess.run([sys.executable, "-I", str(SCRUB)], input=text, capture_output=True, text=True,
                          check=True).stdout


def raw_log() -> str:
    """The provider log's own lines as round 1's capture printed them (grep -n -A: its NNN- / NNN: taken off)."""
    text = (FIX / "tofu-log-raw.txt").read_text().split("\n", 1)[1]
    return "".join(re.sub(r"^\d+[-:]", "", x) + "\n" for x in text.splitlines())


# credentials of the shapes AWS uses, the lab's own fake values ("pyite") among them. The fake key IDs are put
# together at run time, so this file never holds a key ID's shape (the public snapshot's credential check)
FAKE_AKID = "AK" + "IA" + "PYITE0000000TEST"
SECRETS = ["pyite/20261226", FAKE_AKID, "AS" + "IA" + "PYITE0000000TEST",
           "3f0e1c2d4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0", "IQoJb3JpZ2luX2VjEPYITETOKEN",
           "pyiteSecretKey/Example+Shape=", "host;x-amz-date"]


def test_scrubber_takes_every_credential_out():
    sent = next(x for x in CAP[("ctl", TFLOG_RAN)].splitlines() if "ReplaceRoute" in x and "Request Sent" in x)
    assert 'authorization="AWS4-HMAC-SHA256 Credential=pyite/20261226/' in sent and "Signature=*****" in sent
    signed = (sent.replace("Signature=*****", "Signature=" + SECRETS[3])
              .replace("Credential=pyite/", "Credential=" + FAKE_AKID + "/ Credential=pyite/")
              .replace(" http.method=POST", " http.method=POST http.request.header.x_amz_security_token=" + SECRETS[4]))
    lines = raw_log().splitlines()
    k = next(i for i, x in enumerate(lines) if x.startswith("  | Action=DescribeRouteTables"))
    lines[k] = lines[k] + "&X-Amz-Credential=pyite%2F20261226%2Fus-east-1&X-Amz-Signature=" + SECRETS[3] + \
        "&X-Amz-Security-Token=" + SECRETS[4] + "&AWSAccessKeyId=" + SECRETS[2]
    lines += [signed,
              '2026-12-26T07:18:09.100Z [DEBUG] provider: configuring: access_key="pyite" secret_key="'
              + SECRETS[5] + '" token=' + SECRETS[4],
              '  | {"aws_access_key_id": "pyite", "aws_secret_access_key": "' + SECRETS[5] + '", "aws_session_token": "'
              + SECRETS[4] + '"}',
              "  | X-Amz-Security-Token: " + SECRETS[4],
              "  | Authorization: AWS4-HMAC-SHA256 Credential=pyite/20261226/us-east-1/ec2/aws4_request"]
    dirty = "\n".join(lines) + "\n"
    clean = scrub(dirty)
    for sec in SECRETS + ['"pyite"', "=pyite"]:
        assert sec in dirty and sec not in clean, sec
    assert len(clean.splitlines()) == len(dirty.splitlines())
    assert 'http.request.header.authorization="[scrubbed]"' in clean and "Action=DescribeRouteTables" in clean
    # the tab still reads the calls, with their form fields, out of the scrubbed log
    calls = ca.parse_tflog(_joined(clean))
    assert [(c["op"], c["sent"]) for c in calls if c["op"] in ("CreateRouteTable", "ReplaceRoute")] == [
        ("CreateRouteTable", False), ("ReplaceRoute", True)]
    rr = next(c for c in calls if c["op"] == "ReplaceRoute")
    assert ["NatGatewayId", "nat-6b52ebf8986050590"] in rr["params"]
    assert next(c for c in calls if c["op"] == "CreateRouteTable")["answer"][0] == ["routeTableId",
                                                                                   "rtb-151803dbbafcec6c3"]


def _joined(log: str) -> str:
    return subprocess.run(["bash", "-c", ca.TFLOG.split(" | grep -a -v")[0].replace(ca.TF_LOG, "/dev/stdin")],
                          input=log, capture_output=True, text=True).stdout


def test_scrubber_on_the_real_log_changes_only_credentials():
    real = CAP[("ctl", TFLOG_RAN)]
    clean = scrub(real)
    assert "Credential=pyite" in real and "Credential=" not in clean.replace("Credential=[scrubbed]", "")
    strip = lambda cs: [{k: v for k, v in c.items()} for c in cs]
    assert strip(ca.parse_tflog(clean)) == strip(ca.parse_tflog(real))
    assert len(clean.splitlines()) == 26


def wrapper(tmp_path, tofu_body: str) -> Path:
    """images/auto/tofu-wrapper with a stand-in tofu (a shell script), /var/log and /tmp in scratch folders."""
    for d in ("log", "tmp", "bin"):
        (tmp_path / d).mkdir(exist_ok=True)
    fake = tmp_path / "bin/tofu"
    fake.write_text("#!/bin/sh\n" + tofu_body)
    fake.chmod(0o755)
    w = (REPO / "images/auto/tofu-wrapper").read_text()
    w = (w.replace("/usr/local/bin/tofu", str(fake)).replace("/var/log", str(tmp_path / "log"))
         .replace("/tmp/pyite-tofu", str(tmp_path / "tmp/pyite-tofu"))
         .replace("/usr/bin/python3", sys.executable).replace("/usr/local/sbin/pyite-tofu-scrub", str(SCRUB)))
    (tmp_path / "w").write_text(w)
    return tmp_path / "w"


FAKE = ('[ -n "$TF_LOG_PATH" ] && echo "x http.request.header.authorization=\\"AWS4-HMAC-SHA256 Credential=pyite/1\\" HTTP Request Sent" '
        '>> "$TF_LOG_PATH"; echo "out $*"; echo "err" >&2; env | grep "^TF_LOG" | sort >&2; exit 3\n')


def run_w(w, cwd, *args, **env):
    return subprocess.run(["sh", str(w), *args], capture_output=True, text=True, cwd=cwd,
                          env={"PATH": os.environ["PATH"], **env})


def test_switch_is_on_and_one_line():
    w = (REPO / "images/auto/tofu-wrapper").read_text()
    assert [x for x in w.splitlines() if x.startswith("PYITE_TOFU_LOG=")] == ["PYITE_TOFU_LOG=${PYITE_TOFU_LOG:-1}"]
    df = (REPO / "images/auto/Dockerfile").read_text()
    assert "COPY tofu-wrapper /usr/local/sbin/tofu" in df and "COPY tofu-scrub /usr/local/sbin/pyite-tofu-scrub" in df


def test_wrapper_logs_a_cloud_apply_scrubbed_and_keeps_tofus_output(tmp_path):
    w = wrapper(tmp_path, FAKE)
    cloud = tmp_path / "cloud"
    cloud.mkdir()
    (cloud / "main.tf").write_text('provider "aws" {\n  region = "us-east-1"\n}\n')
    r = run_w(w, cloud, "apply", "-auto-approve")
    assert (r.returncode, r.stdout) == (3, "out apply -auto-approve\n")
    assert r.stderr.startswith("err\nTF_LOG_PATH=" + str(tmp_path / "tmp/pyite-tofu."))
    log = tmp_path / "log/tofu.log"
    assert log.read_text() == 'x http.request.header.authorization="[scrubbed]" HTTP Request Sent\n'
    assert oct(log.stat().st_mode & 0o777) == "0o600"
    assert list((tmp_path / "tmp").iterdir()) == []                       # the temporary folder is gone
    run_w(w, tmp_path, "-chdir=cloud", "destroy")                         # each apply or destroy replaces it
    assert log.read_text().count("\n") == 1
    # plan, the switch off for one run, the caller's own TF_LOG: tofu as shipped, the last apply's log kept
    for args, env in ((["plan"], {}), (["apply"], {"PYITE_TOFU_LOG": "0"}), (["apply"], {"TF_LOG": "TRACE"})):
        r = run_w(w, cloud, *args, **env)
        assert (r.returncode, r.stdout) == (3, f"out {' '.join(args)}\n")
        assert "TF_LOG_PROVIDER" not in r.stderr
    assert log.read_text() == 'x http.request.header.authorization="[scrubbed]" HTTP Request Sent\n'


def test_wrapper_leaves_an_automation_lab_as_it_was(tmp_path):
    # the Automation labs' root modules: hashicorp/dns, hashicorp/local, e-breuninger/netbox, never provider "aws"
    w = wrapper(tmp_path, FAKE)
    tf = sorted(p for lab in ("auto-iac-intro", "auto-opentofu", "auto-sot") for p in (REPO / "labs" / lab).rglob("*")
                if p.suffix in (".tf", ".sh", ".md", ".yaml") and p.is_file())
    assert tf and not any(re.search(r'^\s*provider\s+"aws"', p.read_text(errors="replace"), re.M) for p in tf)
    lab = tmp_path / "lab"
    lab.mkdir()
    (lab / "main.tf").write_text('provider "local" {}\nprovider "dns" {}\n')
    r = run_w(w, lab, "apply", "-auto-approve")
    assert (r.returncode, r.stdout, r.stderr) == (3, "out apply -auto-approve\n", "err\n")
    assert not (tmp_path / "log/tofu.log").exists() and list((tmp_path / "tmp").iterdir()) == []


def test_every_cloud_lab_root_module_has_the_aws_provider():
    ctl = sorted((REPO / "labs").glob("cloud-*/**/configs/ctl.sh"))
    assert len(ctl) >= 11
    for f in ctl:
        assert re.search(r'^\s*provider\s+"aws"', f.read_text(), re.M), f


def test_ladder_with_the_provider_log():
    log = ca.parse_tflog(CAP[("ctl", TFLOG_RAN)])
    groups = ca.applies(events())
    x = ca.ladder(groups[0], api="api", ctl="ctl", nodes={"vrouter": node("vrouter")}, tflog=log,
                  prev_end=groups[1]["end"])
    labels = [(m["src"], m["dst"], m["label"]) for m in x["messages"]]
    assert labels == [("ctl", "api", "ReplaceRoute"), ("api", "ctl", "200 ReplaceRoute (13 ms)"),
                      ("api", "cloudsync", "cloudsync reads moto"), ("cloudsync", "vrouter", "generation 7: +0 ~1 -0"),
                      ("vrouter", "cloudsync", "fetch generation 7"),
                      ("vrouter", "vrouter", "undo route table 105 0.0.0.0/0"),
                      ("vrouter", "vrouter", "apply route table 105 0.0.0.0/0"),
                      ("vrouter", "vrouter", "kernel now: 1 line")]
    assert [m["t"] for m in x["messages"]][:2] == [0, 8.0]
    applied = x["messages"][6]
    assert dict(applied["fields"])["Logged"] == "07:18:17.217 (the agent's log)"
    assert x["messages"][-1]["code"] == ["default via 10.32.240.20 dev eth1.240 table rt-private-b onlink"]
    assert "/var/log/cloudsync.log (milliseconds)" in x["notes"][0] and len(x["notes"]) == 1


# ---------------------------------------------------------------- end to end, core.run replaying the capture
def replay(monkeypatch, asked, tflog=True):
    def run(lab, n, cmd, via=None, timeout=60):
        asked.append((n, cmd))
        if cmd == ca.TFLOG:      # the command as the capture ran it (TFLOG_RAN); tflog=False: the switch off, no log
            return SimpleNamespace(returncode=0, stdout=CAP[("ctl", TFLOG_RAN)] if tflog else "", stderr="")
        if (n, cmd) not in CAP:
            raise AssertionError(f"not in the capture: {n}: {cmd}")
        return SimpleNamespace(returncode=0, stdout=CAP[(n, cmd)], stderr="")
    monkeypatch.setattr(core, "run", run)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)


def no_from_to(x, tab):
    words = [x["title"], *x["notes"], *(p["text"] for p in x["pills"]), tab["about"]]
    words += [w for m in x["messages"] for w in [m["label"], *m["what"], *(k for k, _ in m["fields"])]]
    for text in words:            # VISUALIZATION_PLAN §10: source and destination, never "from" or "to"
        assert not re.search(r"\b(from|to)\b", re.sub(r"<[^>]+>", "", text)), text


def test_query_end_to_end(monkeypatch):
    asked = []
    replay(monkeypatch, asked)
    lab = core.find_lab(LAB)
    listing = tabs.listing(lab)
    tab = next(t for t in listing if t["id"] == "cloud-api")
    assert (tab["render"], tab["poll"], tab["evidence"]) == ("ladder", 3, False)
    x = tabs.answer(lab, "cloud-api", {})
    assert [l["id"] for l in x["lanes"]] == ["ctl", "api", "cloudsync", "vrouter"]
    labels = [(m["src"], m["dst"], m["label"]) for m in x["messages"]]
    assert labels[:2] == [("ctl", "api", "ReplaceRoute"), ("api", "ctl", "200 ReplaceRoute (13 ms)")]
    assert ("vrouter", "vrouter", "kernel now: 1 line") in labels
    ts = [m["t"] for m in x["messages"]]
    assert ts == sorted(ts) and ts[0] == 0
    # sent at 13.361, cloudsync read moto at 15.637, vrouter fetched at 17.197 and applied at 17.217
    assert next(m["t"] for m in x["messages"] if m["label"] == "cloudsync reads moto") == pytest.approx(2276.1, abs=1)
    applied = next(m for m in x["messages"] if m["label"] == "apply route table 105 0.0.0.0/0")
    assert applied["t"] == pytest.approx(3856.0, abs=1)
    assert applied["code"] == ["ip route replace 0.0.0.0/0 via 10.32.240.20 dev eth1.240 onlink table 105"]
    assert "whole seconds" not in json.dumps(x)
    no_from_to(x, tab)
    # the state files are read once; a second poll only stats them
    asked.clear()
    _cloud._cache.clear()
    tabs.answer(lab, "cloud-api", {})
    assert ("ctl", ca.STATES) not in asked and ("ctl", ca.STAT) in asked
    if os.environ.get("PYITE_UPDATE_FIXTURES"):
        x["t"] = 1798269520.0
        (FIX / "answer.json").write_text(json.dumps(x, indent=1) + "\n")
        (FIX / "tabs.json").write_text(json.dumps({"tabs": listing}, indent=1) + "\n")
    saved = json.loads((FIX / "answer.json").read_text())
    saved.pop("t")
    x.pop("t", None)
    assert x == saved, "answer.json is stale: PYITE_UPDATE_FIXTURES=1 writes it again"


def test_query_with_the_switch_off(monkeypatch):
    replay(monkeypatch, [], tflog=False)
    lab = core.find_lab(LAB)
    x = tabs.answer(lab, "cloud-api", {})
    ctl = [m for m in x["messages"] if m["src"] == "ctl"]
    assert [m["label"] for m in ctl] == ['update aws_eip.nat["a"]', 'update aws_eip.nat["b"]',
                                         'update aws_route.private_default["b"]', 'update aws_route_table.private["a"]',
                                         'update aws_route_table.private["b"]']
    assert "a refresh" in ctl[0]["what"][0] and ca.SWITCH in ctl[0]["what"][0]
    assert any("is absent" in n and ca.SWITCH in n for n in x["notes"])
    no_from_to(x, next(t for t in tabs.listing(lab) if t["id"] == "cloud-api"))


def test_query_one_node_and_older_applies(monkeypatch):
    replay(monkeypatch, [])
    lab = core.find_lab(LAB)
    x = tabs.answer(lab, "cloud-api", {"apply": "1", "node": "za"})
    assert [l["id"] for l in x["lanes"]] == ["ctl", "api", "cloudsync", "za"]
    assert all(m["src"] in ("ctl", "api", "cloudsync", "za") and m["dst"] in ("ctl", "api", "cloudsync", "za")
               for m in x["messages"])
    with pytest.raises(tabs.TabError):
        tabs.answer(lab, "cloud-api", {"apply": "30"})
    assert ca.validate(lab, {"ctl": "nope"}) == ["ctl: no node nope in this lab"]
    form = ca.form(lab, {})
    assert form[0]["choices"][0] == ["0", "the newest"] and ["za", "za"] in form[1]["choices"]
