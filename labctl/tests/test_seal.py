"""Gitea #1854: a troubleshooting lab's setup scripts (/pyite-init.sh, /pyite-radios.sh) plant its faults, so
labctl takes them off the nodes once they ran. No containers here: the live check is
labctl/tests/vm_seal_check.py, which deploys one FRR, one Linux and one SR Linux troubleshooting lab."""
import os
import subprocess
from pathlib import Path
from types import SimpleNamespace

import pytest

from pyite import core


def fake_lab(lab_id, nodes=("r1", "h1"), data=None):
    return SimpleNamespace(id=lab_id, data=data or {}, nodes={n: {"kind": "host"} for n in nodes},
                           container=lambda n: f"nf-{lab_id}-{n}")


def recorder(monkeypatch, out=None, code=0):
    calls = []

    def sh(cmd, timeout=600, **kw):
        calls.append(cmd)
        name = cmd[4]
        return subprocess.CompletedProcess(cmd, code, (out or {}).get(name, ""), "")
    monkeypatch.setattr(core, "sh", sh)
    return calls


def test_a_troubleshooting_lab_is_sealed_on_every_node(monkeypatch):
    calls = recorder(monkeypatch)
    assert core.seal(fake_lab("ospf-troubleshooting")) == []
    assert [c[:5] for c in calls] == [["docker", "exec", "-u", "0", "nf-ospf-troubleshooting-r1"],
                                      ["docker", "exec", "-u", "0", "nf-ospf-troubleshooting-h1"]]
    script = calls[0][-1]
    assert "/pyite-init.sh" in script and "/pyite-radios.sh" in script and "umount" in script


@pytest.mark.parametrize("lab_id", ["tshoot-asymmetry-ecmp", "inet-troubleshooting-2", "systemd-troubleshooting"])
def test_every_troubleshooting_id_counts(monkeypatch, lab_id):
    calls = recorder(monkeypatch)
    core.seal(fake_lab(lab_id))
    assert len(calls) == 2


@pytest.mark.parametrize("lab, why", [
    (fake_lab("basics-linux-scripting"), "its workbook reads /pyite-init.sh"),
    (fake_lab("reading-troubleshooting-voip", data={"type": "reading"}), "a reading lesson has no faults"),
])
def test_other_labs_keep_their_scripts(monkeypatch, lab, why):
    calls = recorder(monkeypatch)
    assert core.seal(lab) == [], why
    assert calls == [], why


def test_only_the_named_nodes(monkeypatch):
    calls = recorder(monkeypatch)
    core.seal(fake_lab("bgp-troubleshooting"), ["h1"])
    assert [c[4] for c in calls] == ["nf-bgp-troubleshooting-h1"]


def test_a_node_whose_script_stays_is_reported(monkeypatch):
    recorder(monkeypatch, out={"nf-bgp-troubleshooting-h1": "/pyite-init.sh\n"})
    assert core.seal(fake_lab("bgp-troubleshooting")) == ["h1"]


def test_a_node_that_does_not_answer_is_reported(monkeypatch):
    def sh(cmd, timeout=600, **kw):
        raise subprocess.TimeoutExpired(cmd, timeout)
    monkeypatch.setattr(core, "sh", sh)
    assert core.seal(fake_lab("bgp-troubleshooting", nodes=("r1",))) == ["r1"]


def test_the_script_removes_plain_files_and_prints_what_stays(tmp_path):
    gone, ro = tmp_path / "init.sh", tmp_path / "ro" / "radios.sh"
    gone.write_text("ip link set eth1 down   # the fault\n")
    ro.parent.mkdir()
    ro.write_text("x\n")
    missing = tmp_path / "missing.sh"
    os.chmod(ro.parent, 0o555)   # rm fails: as on a node where the bind can't be unmounted
    try:
        r = subprocess.run(["sh", "-c", core.seal_sh((str(gone), str(ro), str(missing)))],
                           capture_output=True, text=True)
    finally:
        os.chmod(ro.parent, 0o755)
    assert r.returncode == 0
    assert not gone.exists()
    if os.geteuid() != 0:   # root removes it anyway
        assert r.stdout.split() == [str(ro)]


def test_seal_falls_back_to_busybox_umount(tmp_path):
    """Keycloak's UBI micro image has no umount but carries BusyBox (sso-troubleshooting, #1854)."""
    bin_ = tmp_path / "bin"
    bin_.mkdir()
    log = tmp_path / "log"
    (bin_ / "busybox").write_text(f'#!/bin/sh\necho "$@" >> {log}\n')
    (bin_ / "busybox").chmod(0o755)
    for tool in ("rm", "sh"):
        (bin_ / tool).symlink_to(subprocess.run(["sh", "-c", f"command -v {tool}"], capture_output=True,
                                                text=True).stdout.strip())
    f = tmp_path / "init.sh"
    f.write_text("x\n")
    subprocess.run([str(bin_ / "sh"), "-c", core.seal_sh((str(f),))], env={"PATH": str(bin_)}, check=True)
    assert log.read_text() == f"umount {f}\n" and not f.exists()


def test_post_deploy_seals_after_the_setup_scripts(monkeypatch, tmp_path):
    order = []
    lab = SimpleNamespace(id="bgp-troubleshooting", run_dir=tmp_path, data={}, nodes={})
    monkeypatch.setattr(core, "wait_ready", lambda lab: order.append("ready"))
    from pyite import history, radios, traffic
    monkeypatch.setattr(radios, "setup", lambda lab: order.append("radios"))
    monkeypatch.setattr(core, "seal", lambda lab, nodes=None: order.append("seal") or [])
    monkeypatch.setattr(history, "clear", lambda lab: None)
    monkeypatch.setattr(history, "ensure", lambda lab: None)
    monkeypatch.setattr(traffic, "start", lambda lab: None)
    assert core.post_deploy(lab, force=True)
    assert order == ["ready", "radios", "seal"]


def test_exposed_lists_what_each_node_still_shows(monkeypatch):
    recorder(monkeypatch, out={"nf-bgp-troubleshooting-r1": "file /pyite-init.sh\nopen /proc/42/fd/255\n"})
    assert core.exposed(fake_lab("bgp-troubleshooting")) == ["r1: file /pyite-init.sh", "r1: open /proc/42/fd/255"]


def test_exposed_asks_nothing_of_other_labs(monkeypatch):
    calls = recorder(monkeypatch)
    assert core.exposed(fake_lab("basics-linux-scripting")) == [] and calls == []


def test_the_exposed_script_runs_clean_where_nothing_is_left():
    r = subprocess.run(["sh", "-c", core.EXPOSED_SH], capture_output=True, text=True)
    assert r.returncode == 0
    assert "file" not in r.stdout   # no /pyite-init.sh on the machine running the tests


def test_the_agent_seals_a_restarted_node_again(monkeypatch, tmp_path):
    """docker restart binds /pyite-init.sh back; containerlab's exec doesn't run again, so labctl agent seals it."""
    from pyite import agent, names
    lab = core.Lab(path=tmp_path, data={"id": "bgp-troubleshooting", "title": "t", "module": "m", "objectives": ["o"]},
                   nodes={"r1": {"kind": "frr"}, "h1": {"kind": "host"}}, links=[])
    monkeypatch.setattr(core.Lab, "clab_name", property(lambda self: "t"))
    monkeypatch.setattr(agent, "_labs_by_clab", lambda: {"t": lab})
    monkeypatch.setattr(core, "_lab_containers", lambda lab: {lab.container(n): "running" for n in lab.nodes})
    monkeypatch.setattr(core, "labctl_deploying", lambda lab: False)
    monkeypatch.setattr(core, "kernel_needs", lambda lab: [])
    monkeypatch.setattr(core, "post_deploy", lambda lab: False)
    monkeypatch.setattr(names, "apply", lambda lab, nodes: [])
    sealed = []
    monkeypatch.setattr(core, "seal", lambda lab, nodes=None: sealed.append(nodes) or [])
    a = agent.Agent()
    a.started["t"] = {lab.container("h1")}
    a.settle("t")
    assert sealed == [["h1"]]


@pytest.mark.parametrize("data, want", [
    ({"troubleshooting": True}, True),                       # any lab made one
    ({"troubleshooting": "drill"}, True),                    # an incident drill: sealed too
    ({"troubleshooting": False}, False),                     # an id with the word that isn't one
    ({"troubleshooting": True, "type": "reading"}, False),   # a reading lesson never is
    ({}, False),
])
def test_the_lab_yaml_flag_decides_before_the_id(data, want):
    assert core.is_troubleshooting(fake_lab("k8sops-incident" if want or not data else "x-troubleshooting",
                                            data=data)) is want


def test_without_the_flag_the_id_decides():
    assert core.is_troubleshooting(fake_lab("ospf-troubleshooting"))
    assert not core.is_troubleshooting(fake_lab("k8sops-incident"))


def test_a_troubleshooting_lab_keeps_node_setup_out_of_exec():
    lab = fake_lab("ospf-troubleshooting")
    lab.nodes["r1"]["exec"] = ["ip link set eth2 mtu 1400"]
    errs = core.troubleshooting_lint(lab)
    assert len(errs) == 1 and "node r1" in errs[0] and "exec" in errs[0]
    lab.data["troubleshooting"] = False   # not one: its exec lines are fine
    assert core.troubleshooting_lint(lab) == []
    lab.data["troubleshooting"] = "yes"   # not a bool: the id decides, and the flag is an error
    assert core.troubleshooting_lint(lab)[0] == "troubleshooting: must be true, false or drill"


def test_every_flagged_incident_drill_counts():
    repo = Path(__file__).resolve().parents[2]
    for f in ["labs/k8s-operate/incident/lab.yaml", *[f"labs/ops-incident/drill/{s}/lab.yaml"
                                                     for s in ("declare", "command", "comms", "handover")]]:
        assert "\ntroubleshooting: drill " in (repo / f).read_text(), f


QUIZ = "```quiz\nq: What does the commander do first?\n- [x] Name the roles\n  why: so everyone knows who decides\n- [ ] Fix it\n  why: no\n```\n"


@pytest.mark.parametrize("flag, quiz_ok", [(True, False), ("drill", True)])
def test_quizzes_only_in_a_drill(flag, quiz_ok):
    lab = fake_lab("k8sops-incident", data={"troubleshooting": flag})
    assert core.is_troubleshooting(lab)
    assert core.is_drill(lab) is (flag == "drill")
    errs = core.quiz_lint(QUIZ, core.is_troubleshooting(lab) and not core.is_drill(lab))
    assert any("no quiz blocks" in e for e in errs) is not quiz_ok


@pytest.mark.parametrize("flag", [True, "drill"])
def test_both_values_forbid_play_steps_and_are_sealed(monkeypatch, flag):
    calls = recorder(monkeypatch)
    lab = fake_lab("k8sops-incident", data={"troubleshooting": flag})
    core.seal(lab)
    assert len(calls) == 2
    src = Path(core.__file__).with_name("validation.py").read_text()   # the play-step rule moved there (core.py split)
    assert "if plays and core.is_troubleshooting(lab):" in src   # the play-step rule asks is_troubleshooting, so both
