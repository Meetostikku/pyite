"""FRR nodes run only the daemons their lab uses (#61), from a per-node daemons file under .run/."""
from pathlib import Path

from conftest import lab_yaml_form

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
    topo = core.yaml.safe_load(core.render(lab_yaml_form(lab)).read_text())["topology"]["nodes"]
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
        assert not any("daemons" in e and ".clab.yml" not in e for e in core.validate(lab)), d
    lab.data["daemons"] = ["notd"]
    lab.nodes[n]["daemons"] = ["zebra"]   # always runs: not a `daemons:` choice
    errs = [e for e in core.validate(lab) if "daemons" in e and ".clab.yml" not in e]
    assert len(errs) == 2 and "ripd" in errs[0]
    assert core.RESTART_RE.search("pkill -x ripd") and core.RESTART_RE.search("kill $(pidof zebra)")



def test_vendors_blocks_start_no_daemon():
    """A ```vendors block shows other vendors' syntax and never runs here, so its keywords (an IOS XE
    `tunnel protection` line, say) start no FRR daemon (#806)."""
    text = "a\n```vendors\nios-xe:\n  cmd: tunnel protection ipsec profile p\n```\nb\n"
    assert core._daemons_in(text) == {"nhrpd"}
    assert core._daemons_in(core._VENDORS_BLOCK.sub("", text)) == set()
    lab = next(l for l in core.all_labs() if l.id == "wan-ipsec-route-based-bgp")
    assert "tunnel protection" in (lab.path / "README.md").read_text()   # in its IOS XE tab only
    assert all(v is not None and "nhrpd" not in v for v in core.frr_daemons(lab).values())


def test_readme_prose_and_lab_ids_start_no_daemon():
    """Only a README's code counts (#876): a lab id in backticks such as `routing-bfd` matches \\bbfd\\b
    (a hyphen is a word boundary), and the prose around code, link targets included, is not run."""
    text = ("Before you start: `routing-bfd` and `routing-vrrp`, and the [bfdd/bfd.h](https://x/bfdd/bfd.h)\n"
            "source. Then run `show bfd peers` on r1.\n"
            "```bash\nvtysh -c 'show ip bgp summary'\n```\n")
    assert core._daemons_in(text) >= {"bfdd", "vrrpd", "bgpd"}            # what matching everything saw
    assert core._daemons_in(core._readme_commands(text)) == {"bfdd", "bgpd"}   # the inline command and the block
    assert core._daemons_in(core._readme_commands("Read `routing-bfd` first.\n")) == set()


def test_a_lab_naming_another_lab_does_not_get_its_daemons():
    """routing-vrrp links `routing-bfd` in Before you start; its routers run vrrpd, not bfdd."""
    lab = next(l for l in core.all_labs() if l.id == "routing-vrrp")
    assert "`routing-bfd`" in (lab.path / "README.md").read_text()
    d = core.frr_daemons(lab)
    assert d and all(v is not None and "bfdd" not in v for v in d.values())
    assert any("vrrpd" in v for v in d.values())


def test_daemons_do_not_depend_on_kinds_off(monkeypatch):
    """#1826: a README's inline lab id is a name even when this install can't run that lab (SR Linux off), so
    the derived daemons, and the .clab.yml labctl writes, are the same on every install."""
    def derive(off):
        monkeypatch.setattr(core, "kinds_off", lambda: set(off))
        core._lab_names.cache_clear()
        by = {l.id: l for l in core.all_labs(include_off=True)}
        return {i: core.frr_daemons(by[i]) for i in ("hostnet-linux-namespaces", "isis-fundamentals-below-ip-three-way-frr")}
    full, no_srl = derive(()), derive({"srl"})
    core._lab_names.cache_clear()
    assert full == no_srl
    assert full["hostnet-linux-namespaces"]["gw"] == {"staticd"}
