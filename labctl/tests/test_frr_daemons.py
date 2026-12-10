"""FRR nodes run only the daemons their lab uses (#61), from a per-node daemons file under .run/."""
from pathlib import Path

from pyite import core

BASE = (core.REPO / "images/frr/daemons").read_text()


def on(text: str) -> set[str]:
    return {l.split("=")[0] for l in text.splitlines() if l.endswith("=yes")}


def test_patterns_are_config_not_prose():
    assert core._daemons_in("router bgp 65001\n neighbor 10.0.0.2 bfd\n") == {"bgpd", "bfdd"}
    assert core._daemons_in("router ospf6\n") == {"ospf6d"}             # not ospfd
    assert core._daemons_in("router ospf\n ip ospf area 0\n") == {"ospfd"}
    assert core._daemons_in("interface eth1\n ip pim\n ip igmp\n") == {"pimd"}
    assert core._daemons_in("router pim6\n ipv6 mld\n") == {"pim6d"}
    assert core._daemons_in("What would BFD or OSPF change? A sharp drop.") == set()


def test_daemons_file_keeps_options_and_turns_off_the_rest():
    text = core.frr_daemons_file(BASE, {"bgpd", "staticd"})
    assert on(text) == {"bgpd", "staticd", "vtysh_enable"}
    assert 'bgpd_options="   -A 127.0.0.1 -M rpki -M bmp"' in text
    assert core.frr_daemons_file(BASE, None) == BASE


def test_series_covers_every_step():
    """A series' labs share containers, so a node's daemons cover every step's solution."""
    lab = next(l for l in core.all_labs() if l.series and l.series["step"] == 1 and "isis" in " ".join(l.data.get("tags") or []))
    d = core.frr_daemons(lab)
    assert all(v is not None and "isisd" in v for n, v in d.items() if (lab.cfg_dir / f"{n}.conf").is_file()
               and "isis" in (lab.cfg_dir / f"{n}.conf").read_text())
    later = core.load_series(lab.series["path"])[-1]
    assert core.frr_daemons(later) == d


def test_lab_and_node_overrides():
    lab = next(l for l in core.all_labs() if not l.series and any(s["kind"] == "frr" for s in l.nodes.values()))
    lab = core.load_lab(lab.path)   # a fresh copy: all_labs() is cached
    n = next(n for n, s in lab.nodes.items() if s["kind"] == "frr")
    lab.data["daemons"] = ["vrrpd"]
    assert "vrrpd" in core.frr_daemons(lab)[n]
    lab.nodes[n]["daemons"] = "all"
    assert core.frr_daemons(lab)[n] is None
    lab.data["daemons"] = "all"
    assert set(core.frr_daemons(lab).values()) == {None}


def test_render_binds_a_per_node_file(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    lab = next(l for l in core.all_labs() if l.id.startswith("big-ai-data-center"))
    topo = core.yaml.safe_load(core.render(lab).read_text())["topology"]["nodes"]
    bind = next(b for b in topo["ss11"]["binds"] if b.endswith(":/etc/frr/daemons:ro"))
    f = Path(bind.split(":")[0])
    assert f.is_relative_to(tmp_path)
    assert on(f.read_text()) == {"bgpd", "staticd", "vtysh_enable"}


def test_nhrpd_is_detected_for_dmvpn():
    """nhrpd is in the registry (#94): `ip nhrp` lines start it, so the DMVPN labs' init script no
    longer starts it by hand (and two copies never run)."""
    assert core._daemons_in("interface gre1\n ip nhrp network-id 1\n tunnel protection vici profile dmvpn\n") == {"nhrpd"}
    assert core._daemons_in("nhrp nflog-group 1\n") == {"nhrpd"}
    assert core._daemons_in("FRR's nhrpd maps overlay addresses") == set()
    lab = next(l for l in core.all_labs() if l.series and l.series["step"] == 1 and "dmvpn" in (l.data.get("tags") or []))
    d = core.frr_daemons(lab)
    assert all("nhrpd" in d[n] for n in ("hub", "spoke1", "spoke2"))
    init = (lab.cfg_dir / "dmvpn-init.sh").read_text()
    assert "/usr/lib/frr/nhrpd" not in init
    assert "nhrpd=no" in BASE and 'nhrpd_options="  -A 127.0.0.1"' in BASE
    assert "nhrpd=yes" in core.frr_daemons_file(BASE, {"nhrpd", "staticd"})


def test_daemons_key_accepts_every_daemon_in_the_image():
    """`daemons:` is checked against images/frr/daemons, not the auto-detect patterns (#347)."""
    names = core.frr_daemon_names()
    assert {l.split("=")[0] for l in BASE.splitlines() if l.endswith(("d=yes", "d=no"))} == set(names)
    assert {"ripd", "eigrpd", "babeld", "fabricd", "sharpd", "nhrpd"} <= set(names)
    assert "zebra" not in names and "vtysh_enable" not in names
    lab = next(l for l in core.all_labs() if not l.series and any(s["kind"] == "frr" for s in l.nodes.values()))
    lab = core.load_lab(lab.path)
    n = next(n for n, s in lab.nodes.items() if s["kind"] == "frr")
    assert not any("daemons" in e for e in core.validate(lab))
    for d in ("ripd", "eigrpd", "babeld", "fabricd"):
        lab.data["daemons"] = [d]
        lab.nodes[n]["daemons"] = [d]
        assert not any("daemons" in e for e in core.validate(lab)), d
    lab.data["daemons"] = ["notd"]
    lab.nodes[n]["daemons"] = ["zebra"]   # always runs: not a `daemons:` choice
    errs = [e for e in core.validate(lab) if "daemons" in e]
    assert len(errs) == 2 and "ripd" in errs[0]
    assert core.RESTART_RE.search("pkill -x ripd") and core.RESTART_RE.search("kill $(pidof zebra)")
