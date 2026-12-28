"""P04: the security platform: test nodes (role: tester), defense tests, checks that
re-run a defense test, the defense tests' own guard rails, and the Networking / Cybersecurity areas."""
import copy
import subprocess
import sys
from pathlib import Path

import re

import pytest

from pyite import core

REPO = Path(__file__).resolve().parents[2]

LAB = """\
title: MAC flooding and a locked port
level: intermediate
objectives: [Lock a port]
topology:
  nodes:
    pc1: {kind: host}
    pc2: {kind: host}
    sw1: {kind: host}
    mallory: {kind: host, role: tester}
  links:
    - pc1:eth1 -- sw1:eth1
    - pc2:eth1 -- sw1:eth2
    - mallory:eth1 -- sw1:eth3
tests:
  - {name: MAC flood from mallory, node: mallory, defense_test: true, cmd: /opt/defense-tests/check-mac-limit -i eth1 -n 2000}
  - {name: Ping pc1 to pc2, node: pc1, cmd: ping -c3 10.0.0.2}
checks:
  - {name: "Baseline: pc1 reaches pc2", node: pc1, via: sh, cmd: ping -c 2 -W 1 10.0.0.2, contains: " 0% packet loss"}
  - name: The flood no longer fills sw1's MAC table
    defense_test: MAC flood from mallory
    node: sw1
    via: sh
    cmd: bridge -j fdb show br br0
    jq: '[.[] | select(.ifname == "eth3" and (.state // "") == "")] | length == 0'
"""


@pytest.fixture
def course(tmp_path, monkeypatch):
    """A tiny course: 02-switching (networking) and 51-lan-defense (cybersecurity, after 02-switching)."""
    labs = tmp_path / "labs"
    monkeypatch.setattr(core, "LABS_DIR", labs)
    monkeypatch.setattr(core, "PACKS_DIR", tmp_path / "packs")
    monkeypatch.delenv("PYITE_PACKS", raising=False)
    labs.mkdir()
    # the course's areas, without its modules: lists: this tiny course is on folder numbers (ADR-0017 fallback)
    (labs / "areas.yaml").write_text(re.sub(r"^\s*modules:.*\n", "", (REPO / "labs/areas.yaml").read_text(), flags=re.M))
    monkeypatch.setattr(core, "_AREAS", (None, []))
    sw = labs / "02-switching"; (sw / "01-mac").mkdir(parents=True)
    (sw / "module.yaml").write_text("title: Switching\ntrack: switching\n")
    (sw / "01-mac" / "lab.yaml").write_text("title: MAC learning\nobjectives: [x]\ntopology:\n  nodes:\n    s1: {kind: host}\n")
    sec = labs / "51-lan-defense"; (sec / "01-mac-limit").mkdir(parents=True)
    (sec / "module.yaml").write_text("title: LAN defense\ntrack: lan-defense\narea: cybersecurity\nafter: 02-switching\n")
    (sec / "01-mac-limit" / "lab.yaml").write_text(LAB)
    return labs


@pytest.fixture
def lab(course):
    from pyite import clabsrc
    clabsrc.migrate(core.find_lab("lan-defense-mac-limit"))   # a course lab's topology is its .clab.yml (ADR-0016)
    return core.find_lab("lan-defense-mac-limit")


def errors(lab, change):
    data = copy.deepcopy(lab.data)
    change(data)
    l2 = core.load_lab_data(lab.path, data)
    return [e for e in core.validate(l2) if "README" not in e]


def test_defense_lab_is_valid_apart_from_its_missing_readme(lab):
    assert [e for e in core.validate(lab) if "README" not in e] == []


def test_area_and_after_come_from_the_module(course):
    sec, net = core.find_lab("lan-defense-mac-limit").summary(), core.find_lab("switching-mac").summary()
    assert (sec["area"], sec["after"]) == ("cybersecurity", "02-switching")
    assert (net["area"], net["after"]) == ("networking", None)      # no area: the first one


def test_areas_are_data(course):
    assert [a["id"] for a in core.areas()][:2] == ["networking", "cybersecurity"]
    (course / "areas.yaml").write_text("areas:\n  - {id: networking, title: Networking}\n  - {id: linux, title: Linux}\n")
    assert [a["id"] for a in core.areas()] == ["networking", "linux"]


def test_bad_area_and_unknown_after_fail_validate(course):
    (course / "51-lan-defense" / "module.yaml").write_text("title: LAN defense\ntrack: lan-defense\narea: hacking\nafter: 99-nope\n")
    errs = core.validate(core.find_lab("lan-defense-mac-limit"))
    assert any("not in labs/areas.yaml" in e for e in errs) and any("after '99-nope'" in e for e in errs)


def test_role_only_tester_on_a_host(lab):
    assert any("role can only be" in e for e in errors(lab, lambda d: d["topology"]["nodes"]["mallory"].update(role="admin")))
    assert any("role can only be" in e for e in errors(lab, lambda d: d["topology"]["nodes"]["sw1"].update(role="tester", kind="frr")))


def test_defense_test_must_run_on_the_test_node(lab):
    def move(d):
        d["tests"][0]["node"] = "pc1"
    assert any("a defense test runs on a node with role: tester" in e for e in errors(lab, move))


def test_check_defense_test_must_name_one_and_pause_is_bounded(lab):
    def bad_name(d):
        d["checks"][1]["defense_test"] = "Ping pc1 to pc2"    # a test, but not a defense test
    def bad_pause(d):
        d["checks"][1]["pause"] = 99
    assert any("is not a test with defense_test: true" in e for e in errors(lab, bad_name))
    assert any("pause is 0 to 30" in e for e in errors(lab, bad_pause))


def test_old_names_still_load(lab):
    """#1503: role: attacker and attack: are the old names of role: tester and defense_test:."""
    data = copy.deepcopy(lab.data)
    data["topology"]["nodes"]["mallory"]["role"] = "attacker"
    data["tests"][0]["attack"] = data["tests"][0].pop("defense_test")
    data["checks"][1]["attack"] = data["checks"][1].pop("defense_test")
    old = core.load_lab_data(lab.path, data)
    assert old.nodes["mallory"]["role"] == "tester"
    assert old.data["tests"][0]["defense_test"] is True and "attack" not in old.data["tests"][0]
    assert old.data["checks"][1]["defense_test"] == "MAC flood from mallory"
    assert [e for e in core.validate(old) if "README" not in e and ".clab.yml" not in e] == []


def test_render_gives_only_the_test_node_the_scripts(lab, tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    topo = core.yaml.safe_load(core.render(lab).read_text())["topology"]["nodes"]
    assert any(b.endswith("security/defense-tests:/opt/defense-tests:ro") for b in topo["mallory"]["binds"])
    assert topo["mallory"]["labels"]["nf-role"] == "tester"
    assert not any("/opt/defense-tests" in b for b in topo["pc1"].get("binds", []))
    assert "role" not in topo["mallory"]


def test_check_reruns_the_defense_test_before_looking(lab, monkeypatch):
    calls = []

    def fake_run(l, node, cmd, via=None, timeout=60):
        calls.append((node, cmd))
        out = "check-mac-limit: sent 2000 frames" if node == "mallory" else "[]"
        return subprocess.CompletedProcess([], 0, out, "")
    monkeypatch.setattr(core, "run", fake_run)
    monkeypatch.setattr(core.time, "sleep", lambda s: None)
    r = core.eval_check(lab, lab.data["checks"][1])
    assert [n for n, _ in calls] == ["mallory", "sw1"]
    assert r["ok"] and r["output"].startswith("[defense test re-run: MAC flood from mallory]")
    r = core.eval_check(lab, lab.data["checks"][0])                # a plain check runs no defense test
    assert calls[-1][0] == "pc1" and len(calls) == 3


DEFENSE_TESTS = REPO / "security/defense-tests"


@pytest.mark.parametrize("script", ["check-mac-limit", "check-arp-inspection", "check-native-vlan", "check-root-guard"])
def test_defense_tests_have_help_and_refuse_eth0(script):
    help_ = subprocess.run([sys.executable, str(DEFENSE_TESTS / script), "--help"], capture_output=True, text=True)
    assert help_.returncode == 0 and "lab links only" in help_.stdout
    sys.path.insert(0, str(DEFENSE_TESTS))
    try:
        import pyite_defense_test
        with pytest.raises(SystemExit, match="refusing interface 'eth0'"):
            pyite_defense_test.check_iface("eth0")
    finally:
        sys.path.remove(str(DEFENSE_TESTS))


def test_defense_test_names_every_security_test_it_runs():
    """Each security lab test that calls defense-test-security names one of its tests (#1135)."""
    out = subprocess.run([sys.executable, str(DEFENSE_TESTS / "defense-test-security")], capture_output=True, text=True)
    assert out.returncode != 0 and "usage: defense-test-security <" in out.stderr
    names = set(out.stderr.split("<", 1)[1].rstrip().rstrip(">").split("|"))
    used = set()
    for f in (REPO / "labs/security").rglob("*.yaml"):
        used |= set(re.findall(r"cmd: /opt/defense-tests/defense-test-security (\S+)", f.read_text()))
    assert used and used <= names
