"""Every FRR node re-registers a static PIM RP that FRR 10.4 lost at startup (#346), from the kind, not per lab."""
import subprocess

from conftest import lab_yaml_form

from pyite import core

SCRIPT = core.REPO / "images/frr/pyite-rp-nht.sh"


def rps(tmp_path, conf: str) -> list[str]:
    f = tmp_path / "frr.conf"
    f.write_text(conf)
    return subprocess.run(["sh", str(SCRIPT), "rps", str(f)], capture_output=True, text=True, check=True).stdout.split()


def test_static_rps_come_from_the_startup_config(tmp_path):
    conf = ("hostname r1\n!\nrouter ospf\n rp 10.9.9.9 is not pim\nexit\n!\n"
            "router pim\n rp 10.255.0.100 239.0.0.0/8\n rp 10.255.0.1\n rp 10.255.0.7 prefix-list X\nexit\n!\n"
            "router pim vrf red\n rp 10.1.1.1 224.0.0.0/4\nexit\n!\nrouter pim6\n rp 2001:db8::1 ff00::/8\nexit\n"
            "ip pim rp 10.255.0.200 232.0.0.0/8\n")
    assert rps(tmp_path, conf) == ["10.255.0.1", "10.255.0.100", "10.255.0.200", "10.255.0.7"]
    assert rps(tmp_path, "hostname r1\nrouter pim\n bsr candidate-rp\nexit\n") == []


def test_every_frr_node_runs_it_and_no_lab_carries_its_own(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    lab = next(l for l in core.all_labs() if l.id == "mcast-anycast-rp-msdp")
    topo = core.yaml.safe_load(core.render(lab_yaml_form(lab)).read_text())["topology"]["nodes"]
    for n in ("r1", "r2", "r3", "r4"):
        assert "sh /usr/lib/frr/pyite-rp-nht.sh" in topo[n]["exec"]
        assert f"{SCRIPT}:/usr/lib/frr/pyite-rp-nht.sh:ro" in topo[n]["binds"]
        assert "init" not in lab.nodes[n]
    assert not (lab.cfg_dir / "rp-nht.sh").exists()


def test_every_frr_node_renumbers_high_ifindexes_before_frr_starts(tmp_path, monkeypatch):
    """pim6d can't add an interface numbered above 65535 as an IPv6 multicast interface (#555)."""
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    lab = next(l for l in core.all_labs() if l.id == "mcast-igmp-mld")
    topo = core.yaml.safe_load(core.render(lab_yaml_form(lab)).read_text())["topology"]["nodes"]
    script = core.REPO / "images/frr/pyite-ifindex.sh"
    for n in ("r1", "r2"):
        assert topo[n]["cmd"] == "sh /usr/lib/frr/pyite-ifindex.sh start"
        assert topo[n]["exec"][:2] == ["sh /usr/lib/frr/pyite-ifindex.sh", "/usr/lib/frr/pyite-links.sh"]
        assert f"{script}:/usr/lib/frr/pyite-ifindex.sh:ro" in topo[n]["binds"]
    assert "cmd" not in topo["h1"]
