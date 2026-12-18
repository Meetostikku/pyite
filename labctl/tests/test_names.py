"""Lab names (Gitea #865): a node's name resolves to its lab address from the lab's ipam plan, not to
containerlab's management address, and Docker's DNS no longer answers other labs' node names."""
import os
import subprocess
from pathlib import Path

import pytest
import yaml

from pyite import agent, clabsrc, core, names

NODES = {"r1": {"kind": "frr"}, "r2": {"kind": "frr"}, "h1": {"kind": "host"}, "h2": {"kind": "host"},
         "k1": {"kind": "host", "mgmt_default": True}, "s1": {"kind": "srl"}}
IPAM = [
    {"prefix": "10.0.12.0/31", "use": "p2p", "hosts": [{"ip": "10.0.12.0", "node": "r1", "iface": "eth1"},
                                                     {"ip": "10.0.12.1", "node": "r2", "iface": "eth1"}]},
    {"prefix": "10.255.0.1/32", "use": "loopback", "hosts": [{"ip": "10.255.0.1", "node": "r1", "iface": "lo"}]},
    {"prefix": "10.255.0.2/32", "use": "loopback", "hosts": [{"ip": "10.255.0.2", "node": "r2", "iface": "lo"}]},
    {"prefix": "192.168.1.0/24", "use": "lan", "hosts": [{"ip": "192.168.1.1", "node": "r1", "iface": "eth2"},
                                                       {"ip": "192.168.1.10", "node": "h1", "iface": "eth1"},
                                                       {"ip": "192.168.1.11", "node": "h1", "iface": "eth1.100"},
                                                       {"ip": "192.168.1.254", "node": "r1", "iface": "vrrp1"},
                                                       {"ip": "192.168.1.254", "node": "r2", "iface": "vrrp1"}]},
    {"prefix": "2001:db8:1::/64", "use": "lan", "hosts": [{"ip": "2001:db8:1::10", "node": "h1", "iface": "eth1"}]},
    {"prefix": "10.9.0.0/24", "use": "lan", "hosts": [{"ip": "10.9.0.5", "node": "s1", "iface": "e1-1"},
                                                    {"ip": "10.9.0.6", "node": "k1", "iface": "eth1"}]},
]


def lab(tmp_path, **data):
    d = {"id": "t", "title": "t", "module": "m", "objectives": ["o"], "ipam": IPAM, **data}
    return core.Lab(path=tmp_path, data=d, nodes={n: dict(s) for n, s in NODES.items()}, links=[])


def table(l):
    return {line.split()[0]: line.split()[1:] for line in names.lines(l)}


def test_a_router_is_its_loopback_and_a_host_its_first_address(tmp_path):
    t = table(lab(tmp_path))
    assert t["10.255.0.1"] == ["r1", "r1-lo"] and t["10.255.0.2"] == ["r2", "r2-lo"]
    assert t["10.0.12.0"] == ["r1-eth1"] and t["192.168.1.1"] == ["r1-eth2"]
    assert t["192.168.1.10"] == ["h1", "h1-eth1"]
    assert t["192.168.1.11"] == ["h1-eth1-100"]          # dots in an interface name become dashes
    assert t["2001:db8:1::10"] == ["h1", "h1-eth1"]      # IPv6 gets the same names
    assert t["10.9.0.5"] == ["s1", "s1-e1-1"]           # SR Linux and k3s nodes are named on the others


def test_a_shared_address_names_no_node_and_unplanned_nodes_get_nothing(tmp_path):
    ls = names.lines(lab(tmp_path))
    assert "192.168.1.254 r1-vrrp1" in ls and "192.168.1.254 r2-vrrp1" in ls
    assert not any(line.split()[1:2] == ["h2"] for line in ls)    # h2 is not in the plan
    assert not any(" h2" in line for line in ls)


def test_name_true_picks_the_address(tmp_path):
    ipam = [{"prefix": "10.1.0.0/24", "use": "lan", "hosts": [{"ip": "10.1.0.10", "node": "h1", "iface": "eth1"}]},
            {"prefix": "10.2.0.0/24", "use": "lan", "hosts": [{"ip": "10.2.0.10", "node": "h1", "iface": "eth2", "name": True}]}]
    t = table(lab(tmp_path, ipam=ipam))
    assert t["10.2.0.10"] == ["h1", "h1-eth2"] and t["10.1.0.10"] == ["h1-eth1"]


def test_names_off(tmp_path):
    for off in (False, "off"):
        l = lab(tmp_path, names=off)
        assert names.lines(l) == [] and names.env(l) == {} and names.validate(l) == []
    assert names.validate(lab(tmp_path, names="dns")) == ["names: on or off, not 'dns'"]
    assert "names" in core.SERIES_SHARED      # a series' labs share one topology, so one setting


def test_the_clab_file_carries_the_names_and_linux_groups_write_them(tmp_path):
    topo, _ = clabsrc.build(lab(tmp_path), tmp_path)
    t = topo["topology"]
    assert list(t)[:2] == ["defaults", "groups"]
    assert t["defaults"]["env"][names.ENV] == "\n".join(names.lines(lab(tmp_path)))
    assert t["groups"]["host"]["exec"][-2:] == [core.MGMT_CUT, names.EXEC]   # after the management cut
    assert t["groups"]["frr"]["exec"][-1] == names.EXEC
    assert names.EXEC not in (t["groups"]["host-mgmt"].get("exec") or [])     # k3s keeps Docker's DNS
    assert names.EXEC not in (t["groups"]["srl"].get("exec") or [])
    text = clabsrc.dump(topo, "t")
    assert f"{names.ENV}: |-\n" in text and yaml.safe_load(text) == topo    # one line per name, read back the same
    off, _ = clabsrc.build(lab(tmp_path, names="off"), tmp_path)
    assert "defaults" not in off["topology"] and names.EXEC not in off["topology"]["groups"]["host"]["exec"]


def run_script(tmp_path, env_names, hostname, hosts=None, script=names.SCRIPT):
    etc = tmp_path / "etc"
    etc.mkdir(exist_ok=True)
    (etc / "hostname").write_text(hostname + "\n")
    (etc / "hosts").write_text(hosts or "127.0.0.1\tlocalhost\nff00::0\tip6-mcastprefix\n172.20.20.5\tr1\n")
    (etc / "resolv.conf").write_text("# Generated by Docker Engine.\nnameserver 127.0.0.11\nsearch .\noptions ndots:0\n")
    sh = script.replace("/etc/", f"{etc}/")
    subprocess.run(["sh", "-c", sh], check=True, env={**os.environ, names.ENV: env_names})
    return (etc / "hosts").read_text(), (etc / "resolv.conf").read_text()


def test_the_script_writes_hosts_and_drops_dockers_dns(tmp_path):
    hosts, resolv = run_script(tmp_path, "10.255.0.1 r1 r1-lo\n192.168.1.10 h1 h1-eth1", "r1")
    assert hosts == ("127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n"
                     "10.255.0.1 r1 r1-lo\n192.168.1.10 h1 h1-eth1\n")      # no management address left
    assert "127.0.0.11" not in resolv and "options ndots:0" in resolv
    hosts, _ = run_script(tmp_path, "10.255.0.1 r1 r1-lo", "h2")          # a node the plan doesn't list
    assert "127.0.1.1 h2\n" in hosts
    hosts, _ = run_script(tmp_path, "10.255.0.1 r1-lo", "r1")                # r1-lo is not r1
    assert "127.0.1.1 r1\n" in hosts


def test_after_a_restart_only_dockers_own_file_is_written_again(tmp_path):
    mine = "127.0.0.1 localhost\n192.168.29.1 repo1.lab.example repo1\n"
    with pytest.raises(subprocess.CalledProcessError):     # exit 3: left alone
        run_script(tmp_path, "10.255.0.1 r1", "r1", hosts=mine, script=names.AGAIN)
    hosts, resolv = (tmp_path / "etc" / "hosts").read_text(), (tmp_path / "etc" / "resolv.conf").read_text()
    assert hosts == mine and "127.0.0.11" in resolv
    hosts, _ = run_script(tmp_path, "10.255.0.1 r1", "r1", script=names.AGAIN)
    assert "10.255.0.1 r1\n" in hosts and "172.20.20.5" not in hosts


def test_the_agent_writes_names_again_on_a_restarted_node_only(monkeypatch, tmp_path):
    l = lab(tmp_path)
    monkeypatch.setattr(core.Lab, "clab_name", property(lambda self: "t"))
    monkeypatch.setattr(agent, "_labs_by_clab", lambda: {"t": l})
    monkeypatch.setattr(core, "_lab_containers", lambda lab: {lab.container(n): "running" for n in lab.nodes})
    monkeypatch.setattr(core, "labctl_deploying", lambda lab: False)
    monkeypatch.setattr(core, "kernel_needs", lambda lab: [])
    monkeypatch.setattr(core, "post_deploy", lambda lab: False)
    calls = []
    monkeypatch.setattr(core, "sh", lambda argv, timeout=0: calls.append(argv) or subprocess.CompletedProcess(argv, 0))
    a = agent.Agent()
    a.started["t"] = {l.container("h1"), l.container("s1"), l.container("k1")}
    a.settle("t")
    assert [c[2] for c in calls] == [l.container("h1")]      # not SR Linux, not the k3s node
    assert calls[0][-1] == names.AGAIN
    calls.clear()
    a.settle("t")                                              # nothing restarted since
    assert calls == []


def test_every_curriculum_clab_file_has_its_names(monkeypatch):
    monkeypatch.delenv(core.PREFIX_ENV, raising=False)
    l = core.find_lab("basics-linux-network-commands")
    raw = yaml.safe_load(Path(l.clab_source).read_text())
    assert raw["topology"]["defaults"]["env"][names.ENV] == "\n".join(names.lines(l))
