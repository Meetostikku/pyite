"""P04: the security platform (docs/SECURITY_TRACK.md): attacker nodes, attack tests, checks that
re-run the attack, the attack scripts' own guard rails, and the Networking / Cybersecurity areas."""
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
    mallory: {kind: host, role: attacker}
  links:
    - pc1:eth1 -- sw1:eth1
    - pc2:eth1 -- sw1:eth2
    - mallory:eth1 -- sw1:eth3
tests:
  - {name: MAC flood from mallory, node: mallory, attack: true, cmd: /opt/attacks/mac-flood -i eth1 -n 2000}
  - {name: Ping pc1 to pc2, node: pc1, cmd: ping -c3 10.0.0.2}
checks:
  - {name: "Baseline: pc1 reaches pc2", node: pc1, via: sh, cmd: ping -c 2 -W 1 10.0.0.2, contains: " 0% packet loss"}
  - name: The flood no longer fills sw1's MAC table
    attack: MAC flood from mallory
    node: sw1
    via: sh
    cmd: bridge -j fdb show br br0
    jq: '[.[] | select(.ifname == "eth3" and (.state // "") == "")] | length == 0'
"""


@pytest.fixture
def course(tmp_path, monkeypatch):
    """A tiny course: 02-switching (networking) and 51-lan-attacks (cybersecurity, after 02-switching)."""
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
    sec = labs / "51-lan-attacks"; (sec / "01-mac-flood").mkdir(parents=True)
    (sec / "module.yaml").write_text("title: LAN attacks\ntrack: lan-attacks\narea: cybersecurity\nafter: 02-switching\n")
    (sec / "01-mac-flood" / "lab.yaml").write_text(LAB)
    return labs


@pytest.fixture
def lab(course):
    from pyite import clabsrc
    clabsrc.migrate(core.find_lab("lan-attacks-mac-flood"))   # a course lab's topology is its .clab.yml (ADR-0016)
    return core.find_lab("lan-attacks-mac-flood")


def errors(lab, change):
    data = copy.deepcopy(lab.data)
    change(data)
    l2 = core.load_lab_data(lab.path, data)
    return [e for e in core.validate(l2) if "README" not in e]


def test_attack_lab_is_valid_apart_from_its_missing_readme(lab):
    assert [e for e in core.validate(lab) if "README" not in e] == []


def test_area_and_after_come_from_the_module(course):
    sec, net = core.find_lab("lan-attacks-mac-flood").summary(), core.find_lab("switching-mac").summary()
    assert (sec["area"], sec["after"]) == ("cybersecurity", "02-switching")
    assert (net["area"], net["after"]) == ("networking", None)      # no area: the first one


def test_areas_are_data(course):
    assert [a["id"] for a in core.areas()][:2] == ["networking", "cybersecurity"]
    (course / "areas.yaml").write_text("areas:\n  - {id: networking, title: Networking}\n  - {id: linux, title: Linux}\n")
    assert [a["id"] for a in core.areas()] == ["networking", "linux"]


def test_bad_area_and_unknown_after_fail_validate(course):
    (course / "51-lan-attacks" / "module.yaml").write_text("title: LAN attacks\ntrack: lan-attacks\narea: hacking\nafter: 99-nope\n")
    errs = core.validate(core.find_lab("lan-attacks-mac-flood"))
    assert any("not in labs/areas.yaml" in e for e in errs) and any("after '99-nope'" in e for e in errs)


def test_role_only_attacker_on_a_host(lab):
    assert any("role can only be" in e for e in errors(lab, lambda d: d["topology"]["nodes"]["mallory"].update(role="admin")))
    assert any("role can only be" in e for e in errors(lab, lambda d: d["topology"]["nodes"]["sw1"].update(role="attacker", kind="frr")))


def test_attack_test_must_run_on_the_attacker(lab):
    def move(d):
        d["tests"][0]["node"] = "pc1"
    assert any("an attack runs on a node with role: attacker" in e for e in errors(lab, move))


def test_check_attack_must_name_an_attack_and_pause_is_bounded(lab):
    def bad_name(d):
        d["checks"][1]["attack"] = "Ping pc1 to pc2"    # a test, but not an attack
    def bad_pause(d):
        d["checks"][1]["pause"] = 99
    assert any("is not a test with attack: true" in e for e in errors(lab, bad_name))
    assert any("pause is 0 to 30" in e for e in errors(lab, bad_pause))


def test_render_gives_only_the_attacker_the_scripts(lab, tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    topo = core.yaml.safe_load(core.render(lab).read_text())["topology"]["nodes"]
    assert any(b.endswith("security/attacks:/opt/attacks:ro") for b in topo["mallory"]["binds"])
    assert topo["mallory"]["labels"]["nf-role"] == "attacker"
    assert not any("/opt/attacks" in b for b in topo["pc1"].get("binds", []))
    assert "role" not in topo["mallory"]


def test_check_reruns_the_attack_before_looking(lab, monkeypatch):
    calls = []

    def fake_run(l, node, cmd, via=None, timeout=60):
        calls.append((node, cmd))
        out = "mac-flood: sent 2000 frames" if node == "mallory" else "[]"
        return subprocess.CompletedProcess([], 0, out, "")
    monkeypatch.setattr(core, "run", fake_run)
    monkeypatch.setattr(core.time, "sleep", lambda s: None)
    r = core.eval_check(lab, lab.data["checks"][1])
    assert [n for n, _ in calls] == ["mallory", "sw1"]
    assert r["ok"] and r["output"].startswith("[attack re-run: MAC flood from mallory]")
    r = core.eval_check(lab, lab.data["checks"][0])                # a plain check runs no attack
    assert calls[-1][0] == "pc1" and len(calls) == 3


ATTACKS = REPO / "security/attacks"


@pytest.mark.parametrize("script", ["mac-flood", "arp-spoof", "double-tag", "bpdu-root"])
def test_attack_scripts_have_help_and_refuse_eth0(script):
    help_ = subprocess.run([sys.executable, str(ATTACKS / script), "--help"], capture_output=True, text=True)
    assert help_.returncode == 0 and "lab links only" in help_.stdout
    sys.path.insert(0, str(ATTACKS))
    try:
        import pyite_attack
        with pytest.raises(SystemExit, match="refusing interface 'eth0'"):
            pyite_attack.check_iface("eth0")
    finally:
        sys.path.remove(str(ATTACKS))
