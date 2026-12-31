"""pyite-rootd (ADR-0022 step 2): the helper on a temporary socket in this process, priv.py as its client.

No lab runs: core.sh and the lab lookup are stood in for, and spawns run a harmless sh instead of docker.
"""
import json
import os
import socket
import struct
import shutil
import subprocess
import tempfile
import threading
from pathlib import Path

import pytest

from conftest import FakeLab
from pyite import actions_rootd, core, priv, rootd


@pytest.fixture
def helper(monkeypatch, tmp_path):
    d = Path(tempfile.mkdtemp(prefix="rd", dir="/tmp"))   # a Unix socket path must be short (104 bytes on macOS)
    sock, log = d / "s", tmp_path / "rootd.jsonl"
    monkeypatch.setattr(rootd, "SOCKET", sock)
    monkeypatch.setattr(rootd, "LOG", log)
    monkeypatch.setattr(rootd, "allowed", lambda uid, gid: uid == os.getuid())
    monkeypatch.setenv("PYITE_ROOT_HELPER", "on")
    monkeypatch.delenv("PYITE_LAB_PREFIX", raising=False)
    lab = FakeLab("t-lab", {"r1": {"kind": "frr"}, "h1": {"kind": "host"}}, [])
    lab.reading = False
    monkeypatch.setattr(core, "find_lab", lambda lid: lab if lid == "t-lab" else (_ for _ in ()).throw(core.LabError(f"no lab {lid}")))
    ran = []
    monkeypatch.setattr(core, "sh", lambda argv, **kw: ran.append((argv, kw)) or subprocess.CompletedProcess(argv, 0, "out\n", ""))
    ready, stop = threading.Event(), threading.Event()
    t = threading.Thread(target=rootd.serve, args=(sock, ready, stop), daemon=True)
    t.start()
    assert ready.wait(5)
    yield lab, ran, log
    stop.set()
    t.join(5)
    shutil.rmtree(d, ignore_errors=True)


def test_status(helper):
    r = rootd.call("helper.status", {})
    assert r["protocol"] == rootd.PROTOCOL and r["pid"] == os.getpid()


def test_node_exec_goes_through_the_helper_with_the_same_argv(helper):
    lab, ran, log = helper
    r = priv.node_exec(lab, "r1", ["vtysh", "-c", "show ip route"], timeout=30)
    assert r.returncode == 0 and r.stdout == "out\n"
    assert ran == [(["docker", "exec", lab.container("r1"), "vtysh", "-c", "show ip route"], {"timeout": 30})]
    entries = [json.loads(line) for line in log.read_text().splitlines()]
    assert any(e.get("action") == "node.exec" and e.get("ok") for e in entries)


def test_input_is_passed_but_not_logged(helper):
    lab, ran, log = helper
    priv.node_exec(lab, "h1", ["sh", "-s"], input="secret script\n")
    assert ran[-1][1]["input"] == "secret script\n" and ran[-1][0][2] == "-i"
    assert "secret script" not in log.read_text() and "<14 chars>" in log.read_text()


def test_unknown_node_and_lab_are_refused(helper):
    lab, ran, _ = helper
    with pytest.raises(core.LabError, match="no node"):
        rootd.call("node.exec", {"lab": "t-lab", "node": "nope", "argv": ["true"]})
    with pytest.raises(core.LabError, match="no lab"):
        rootd.call("node.exec", {"lab": "other", "node": "r1", "argv": ["true"]})
    with pytest.raises(core.LabError, match="bad lab"):
        rootd.call("node.exec", {"lab": "../../etc", "node": "r1", "argv": ["true"]})
    assert ran == []


def test_unknown_action_and_old_protocol_are_refused(helper):
    with pytest.raises(core.LabError, match="unknown action"):
        rootd.call("shell.root", {})
    s = rootd.connect()
    rootd.send(s, {"v": 0, "action": "helper.status", "params": {}})
    reply, _ = rootd.recv(s)
    assert not reply["ok"] and reply["kind"] == "refused" and "protocol" in reply["error"]


def test_an_oversized_frame_is_refused(helper):
    s = rootd.connect()
    s.sendall(struct.pack(">I", rootd.MAX_FRAME + 1))
    reply, _ = rootd.recv(s)
    assert not reply["ok"] and "MB" in reply["error"]


def test_a_caller_not_allowed_is_refused(helper, monkeypatch):
    monkeypatch.setattr(rootd, "allowed", lambda uid, gid: False)
    with pytest.raises(core.LabError, match="not allowed"):
        rootd.call("helper.status", {})


def test_docker_read_only(helper):
    lab, ran, _ = helper
    assert priv.docker_read(["ps", "-q"]).stdout == "out\n"
    with pytest.raises(core.LabError, match="read-only"):
        priv.docker_read(["run", "alpine"])
    with pytest.raises(core.LabError, match="connection options"):
        rootd.call("docker.read", {"args": ["-H", "tcp://x", "ps"]})
    with pytest.raises(core.LabError, match="read-only"):
        rootd.call("docker.read", {"args": ["rm", "-f", "x"]})


def test_deploy_internals_refuse_outside_the_helper(helper):
    with pytest.raises(core.LabError, match="only inside the root helper"):
        priv.docker_rm(["clab-x-r1"])
    with pytest.raises(core.LabError, match="only inside the root helper"):
        priv.block(["losetup", "-d", "/dev/loop0"])


def test_netns_by_pid_only_for_a_lab_node(helper, monkeypatch):
    monkeypatch.setattr(actions_rootd, "_lab_pids", lambda: {4242: ""})
    lab, ran, _ = helper
    assert priv.netns_at(4242, ["ip", "-j", "link"]).returncode == 0
    assert ran[-1][0] == ["nsenter", "-t", "4242", "-n", "ip", "-j", "link"]
    with pytest.raises(core.LabError, match="not a lab node"):
        priv.netns_at(1234, ["ip", "-j", "link"])
    with pytest.raises(core.LabError, match="not allowed"):
        priv.netns_at(4242, ["sh", "-c", "id"])


def test_a_spawn_streams_and_exits(helper, monkeypatch):
    monkeypatch.setattr(actions_rootd.priv, "_exec_argv", lambda *a, **k: ["sh", "-c", "echo hello; exit 3"])
    lab, _, _ = helper
    p = priv.node_popen(lab, "r1", ["ping", "x"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    assert p.stdout.read() == "hello\n"
    assert p.wait(timeout=5) == 3


def test_a_spawn_can_be_stopped(helper, monkeypatch):
    monkeypatch.setattr(actions_rootd.priv, "_exec_argv", lambda *a, **k: ["sleep", "30"])
    lab, _, _ = helper
    p = priv.node_popen(lab, "r1", ["sleep", "30"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    assert p.poll() is None
    p.terminate()
    assert p.wait(timeout=5) == -15


def test_the_helper_down_says_how_to_start_it(monkeypatch, tmp_path):
    monkeypatch.setattr(rootd, "SOCKET", Path("/tmp/pyite-no-such-rootd.sock"))
    monkeypatch.setenv("PYITE_ROOT_HELPER", "on")
    with pytest.raises(core.LabError, match="systemctl start pyite-rootd.socket"):
        rootd.call("helper.status", {})


def test_off_runs_in_process(monkeypatch):
    monkeypatch.setenv("PYITE_ROOT_HELPER", "off")
    monkeypatch.setattr(rootd, "connect", lambda *a: pytest.fail("no helper with root_helper off"))
    ran = []
    monkeypatch.setattr(core, "sh", lambda argv, **kw: ran.append(argv) or subprocess.CompletedProcess(argv, 0, "", ""))
    lab = FakeLab("t-lab", {"r1": {"kind": "frr"}}, [])
    priv.node_exec(lab, "r1", ["true"])
    assert ran == [["docker", "exec", lab.container("r1"), "true"]]


def test_labctl_skips_sudo_when_the_helper_does_the_root_work(monkeypatch):
    from pyite import cli
    monkeypatch.setattr(os, "geteuid", lambda: 501)
    monkeypatch.setattr(os, "execvp", lambda *a: pytest.fail(f"labctl re-ran itself under sudo: {a}"))
    monkeypatch.setenv("PYITE_ROOT_HELPER", "on")
    monkeypatch.setattr(cli, "cmd_status", lambda a: 0)
    assert cli.main(["status"]) == 0


def test_labctl_rootd_still_needs_root(monkeypatch):
    from pyite import cli
    seen = []
    monkeypatch.setattr(os, "geteuid", lambda: 501)
    monkeypatch.setattr(os, "execvp", lambda prog, argv: seen.append(argv) or (_ for _ in ()).throw(SystemExit(0)))
    monkeypatch.setenv("PYITE_ROOT_HELPER", "on")
    with pytest.raises(SystemExit):
        cli.main(["rootd"])
    assert seen and seen[0][0] == "sudo" and "--preserve-env=PYITE_ROOT_HELPER" in seen[0]


def test_settings_helper_on_off(tmp_path):
    import sys as _sys
    script = Path(__file__).resolve().parents[2] / "scripts" / "pyite-settings.py"
    f = tmp_path / "settings.yaml"
    run = lambda *a: subprocess.run([_sys.executable, str(script), str(f), *a], capture_output=True, text=True)
    assert run("helper").stdout.strip() == "off"
    assert run("helper", "on").returncode == 0 and run("helper").stdout.strip() == "on"
    assert "root_helper: 'on'" in f.read_text() or "root_helper: on" in f.read_text()
    assert run("helper", "off").returncode == 0 and run("helper").stdout.strip() == "off"
    assert run("helper", "maybe").returncode == 2


def test_a_lab_tests_image_tags_reach_the_helpers_deploy(helper, monkeypatch):
    from pyite import clabsrc
    seen = []
    monkeypatch.setattr(core, "start", lambda lab: seen.append(clabsrc.image_tag_map()) or [])
    monkeypatch.setenv("PYITE_IMAGE_TAG_MAP", "pyite/frr=k-0123abcd")
    lab = helper[0]
    priv.lab_start(lab)
    assert seen == [{"pyite/frr:latest": "pyite/frr:k-0123abcd"}]
    monkeypatch.delenv("PYITE_IMAGE_TAG_MAP")
    priv.lab_start(lab)
    assert seen[-1] == {}   # the helper's own environment never counts
    monkeypatch.setenv("PYITE_IMAGE_TAG_MAP", "pyite/notabuild=k-1")
    with pytest.raises(core.LabError, match="image_tags"):
        priv.lab_start(lab)


def test_a_refused_spawn_leaves_no_half_made_process(helper, recwarn):
    import gc
    with pytest.raises(core.LabError):
        rootd.RemoteProc("node.popen", {"lab": "t-lab", "node": "nope", "argv": ["true"]})
    gc.collect()   # its __del__ ran: nothing raised there (Gitea #2910)
