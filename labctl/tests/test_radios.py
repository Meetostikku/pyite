"""Simulated Wi-Fi radios (radios.py, ADR-0018): the lab field, the plan labctl hands the netlink child, the
netlink messages, the .clab.yml label and bind, the kernel preflight, post-deploy and stop. No kernel needed:
the VM check is labctl/tests/vm_radios_check.py."""
import struct
import subprocess

import pytest
import yaml

from conftest import FIXTURES
from pyite import clabsrc, core, radios

FIX = FIXTURES / "radios-lab"


def fixture_lab():
    return core.load_lab(FIX)


# ---------------------------------------------------------------- the field


def test_parse_label_takes_a_list_a_string_or_a_count():
    assert radios.parse_label(["wlan0", "mon0"]) == ["wlan0", "mon0"]
    assert radios.parse_label("wlan0 mon0") == ["wlan0", "mon0"]
    assert radios.parse_label(2) == ["wlan0", "wlan1"]
    assert radios.parse_label("2") == ["wlan0", "wlan1"]
    assert radios.parse_label(None) == [] and radios.parse_label("") == []
    with pytest.raises(ValueError):
        radios.parse_label(True)


def test_errors():
    nodes = {"r1": {"kind": "frr", "radios": ["wlan0"]}, "h1": {"kind": "host", "radios": ["eth1", "wlan0", "wlan0"]},
             "h2": {"kind": "host", "radio_init": "h2.sh"}, "h3": {"kind": "host", "radios": [f"wlan{i}" for i in range(9)]},
             "ok": {"kind": "host", "radios": ["wlan0", "mon0"], "radio_init": "ok.sh"}}
    errs = radios.errors(nodes)
    assert any("r1: radios are for host nodes" in e for e in errs)
    assert any("h1: radio names eth1 must be wlanN or monN" in e for e in errs)
    assert any("h1: a radio name is listed twice" in e for e in errs)
    assert any("h2: radio_init without radios" in e for e in errs)
    assert any("h3: at most 8 radios" in e for e in errs)
    assert not any("node ok:" in e for e in errs)


def test_the_fixture_lab_reads_and_validates():
    lab = fixture_lab()
    assert radios.radio_nodes(lab.nodes) == {"ap1": ["wlan0"], "sta1": ["wlan0"], "sensor": ["mon0"]}
    assert not [e for e in core.validate(lab) if "radio" in e]


# ---------------------------------------------------------------- the plan


def test_plan_names_addresses_and_types():
    lab = fixture_lab()
    pids = {"ap1": 11, "sta1": 12, "sensor": 13}
    p = radios.plan("radios-lab", lab.nodes, lambda n: f"nf-radios-lab-{n}", pids)
    assert [(e["node"], e["ifname"], e["monitor"], e["pid"]) for e in p] == [
        ("ap1", "wlan0", False, 11), ("sta1", "wlan0", False, 12), ("sensor", "mon0", True, 13)]
    assert [e["phy"] for e in p] == ["nf-radios-lab-ap1-0", "nf-radios-lab-sta1-0", "nf-radios-lab-sensor-0"]
    macs = [e["mac"] for e in p]
    assert len(set(macs)) == 3 and all(m.startswith("02:") for m in macs)
    assert [m[-5:] for m in macs] == ["01:00", "02:00", "03:00"]          # node number, radio number
    again = radios.plan("radios-lab", lab.nodes, lambda n: f"nf-radios-lab-{n}", pids)
    assert [e["mac"] for e in again] == macs                              # the same lab: the same addresses
    other = radios.plan("ci--radios-lab", lab.nodes, lambda n: f"nf-ci--radios-lab-{n}", pids)
    assert {e["mac"] for e in other}.isdisjoint(macs)                     # another copy: other addresses


def test_phy_names_stay_within_the_kernel_limit():
    long = "nf-" + "x" * 80
    assert len(radios.phy_name(long, 3)) <= 64 and radios.phy_name(long, 3).endswith("-3")
    assert radios.phy_name(long, 3) != radios.phy_name(long + "y", 3)


def test_remac_keeps_node_and_radio_numbers():
    m = radios.lab_mac("lab", 4, 1)
    n = radios.remac(m, 0)
    assert n != m and n.startswith("02:") and n.endswith(":04:01")


# ---------------------------------------------------------------- netlink messages


def test_attributes_are_padded_and_read_back():
    a = radios.nla_str(radios.HWSIM_ATTR_RADIO_NAME, "abc") + radios.nla(radios.HWSIM_ATTR_NO_VIF, b"") + \
        radios.nla_u32(radios.NL80211_ATTR_PID, 4242)
    assert len(a) % 4 == 0
    got = radios.parse_attrs(a)
    assert got[radios.HWSIM_ATTR_RADIO_NAME] == b"abc\0" and got[radios.HWSIM_ATTR_NO_VIF] == b""
    assert struct.unpack("I", got[radios.NL80211_ATTR_PID])[0] == 4242
    nested = radios.nla(radios.NL80211_ATTR_MNTR_FLAGS | radios.NLA_F_NESTED, radios.nla(radios.NL80211_MNTR_FLAG_OTHER_BSS, b""))
    assert radios.NL80211_ATTR_MNTR_FLAGS in radios.parse_attrs(nested)


class FakeSock:
    """Answers each request with the replies a test queues; records what was sent."""

    def __init__(self, answers):
        self.answers, self.sent = answers, []

    def send(self, b):
        self.sent.append(b)

    def recv(self, n):
        seq = struct.unpack_from("I", self.sent[-1], 8)[0]
        out = b""
        for typ, payload in self.answers.pop(0):
            out += struct.pack("IHHII", 16 + len(payload), typ, 0, seq, 0) + payload
        return out

    def close(self):
        pass


def genl(answers):
    g = radios.Genl.__new__(radios.Genl)
    g.s, g.seq = FakeSock(answers), 0
    return g


def ack(err):
    return (radios.NLMSG_ERROR, struct.pack("i", err) + b"\0" * 16)


def test_new_radio_returns_its_id_and_sends_name_no_vif_and_address():
    g = genl([[ack(7)]])
    assert radios.new_radio(g, 30, "nf-lab-ap1-0", "02:aa:bb:cc:01:00") == 7
    msg = g.s.sent[0]
    assert struct.unpack_from("H", msg, 4)[0] == 30 and msg[16] == radios.HWSIM_CMD_NEW_RADIO
    a = radios.parse_attrs(msg[20:])
    assert a[radios.HWSIM_ATTR_RADIO_NAME] == b"nf-lab-ap1-0\0" and radios.HWSIM_ATTR_NO_VIF in a
    assert a[radios.HWSIM_ATTR_PERM_ADDR][:6] == bytes.fromhex("02aabbcc0100")


def test_a_netlink_error_names_what_failed():
    g = genl([[ack(-17)]])
    with pytest.raises(radios.NetlinkError) as e:
        radios.new_radio(g, 30, "x", None)
    assert e.value.errno == 17 and "new radio x" in str(e.value)


def test_wiphys_reads_a_dump():
    def wiphy(i, name):
        return (28, b"\x01\x01\0\0" + radios.nla_u32(radios.NL80211_ATTR_WIPHY, i) + radios.nla_str(radios.NL80211_ATTR_WIPHY_NAME, name))
    g = genl([[wiphy(5, "nf-lab-ap1-0"), wiphy(6, "nf-lab-sta1-0"), (radios.NLMSG_DONE, b"\0" * 4)]])
    assert radios.wiphys(g, 28) == {"nf-lab-ap1-0": 5, "nf-lab-sta1-0": 6}


def test_family_lookup():
    reply = (radios.GENL_ID_CTRL, b"\x01\x02\0\0" + radios.nla(radios.CTRL_ATTR_FAMILY_ID, struct.pack("H", 33) + b"\0\0"))
    assert genl([[reply, ack(0)]]).family("MAC80211_HWSIM") == 33


# ---------------------------------------------------------------- the .clab.yml


def test_the_clab_file_carries_the_label_and_the_radio_script(tmp_path):
    lab = fixture_lab()
    topo, _ = clabsrc.build(lab, FIX)
    n = topo["topology"]["nodes"]
    assert n["ap1"]["labels"][clabsrc.RADIOS_LABEL] == "wlan0"
    assert n["sensor"]["labels"][clabsrc.RADIOS_LABEL] == "mon0"
    assert "configs/ap1-radios.sh:/pyite-radios.sh:ro" in n["ap1"]["binds"]
    f = tmp_path / "radios-lab.clab.yml"
    f.write_text(yaml.safe_dump(topo))
    back = clabsrc.topology(f)["nodes"]
    assert back["ap1"]["radios"] == ["wlan0"] and back["ap1"]["radio_init"] == "ap1-radios.sh"
    assert back["sensor"]["radios"] == ["mon0"] and "radio_init" not in back["sensor"]


def test_the_lab_yaml_path_binds_the_radio_script(monkeypatch, tmp_path):
    monkeypatch.delenv(core.PREFIX_ENV, raising=False)
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    raw = yaml.safe_load(core.render(fixture_lab()).read_text())
    assert any(b.endswith("ap1-radios.sh:/pyite-radios.sh:ro") for b in raw["topology"]["nodes"]["ap1"]["binds"])


# ---------------------------------------------------------------- kernel, deploy, stop


def test_a_lab_with_radios_needs_hwsim_loaded_without_radios(monkeypatch):
    assert radios.MODULE in core.kernel_needs(fixture_lab())
    seen = []
    monkeypatch.setattr(core.Path, "exists", lambda self: False)
    monkeypatch.setattr(core.subprocess, "run", lambda argv, **k: seen.append(argv) or subprocess.CompletedProcess(argv, 0))
    assert core._module_ok("mac80211_hwsim")
    assert seen == [["modprobe", "mac80211_hwsim", "radios=0"]]


def test_install_sets_hwsim_options_and_never_loads_it_at_boot():
    sh = (core.REPO / "scripts" / "install.sh").read_text()
    assert '"$REPO/scripts/host/pyite-modprobe.conf" /etc/modprobe.d/pyite.conf' in sh
    assert "options mac80211_hwsim radios=0" in (core.REPO / "scripts/host/pyite-modprobe.conf").read_text()
    from pyite import hostcheck
    assert radios.MODULE not in hostcheck.wanted_modules()


def test_setup_runs_the_child_then_each_radio_script(monkeypatch):
    lab = fixture_lab()
    calls, ran = [], []
    monkeypatch.setattr(core, "pid", lambda l, n: {"ap1": 1, "sta1": 2, "sensor": 3}[n])
    monkeypatch.setattr(radios, "_child", lambda cmd, entries, timeout=60: calls.append((cmd, entries)) or {"ok": True})
    monkeypatch.setattr(core, "sh", lambda argv, **k: ran.append(argv) or subprocess.CompletedProcess(argv, 0))
    assert radios.setup(lab) == ""
    assert [c[0] for c in calls] == ["setup"] and len(calls[0][1]) == 3
    assert [a[2] for a in ran] == [lab.container("ap1"), lab.container("sta1")]   # nodes with radio_init only
    assert all(radios.INIT_TARGET in a[-1] and radios.INIT_LOG in a[-1] for a in ran)


def test_a_failed_setup_removes_what_it_made(monkeypatch):
    lab = fixture_lab()
    calls = []
    monkeypatch.setattr(core, "pid", lambda l, n: 9)
    monkeypatch.setattr(radios, "_child", lambda cmd, e, timeout=60: calls.append(cmd) or {"ok": cmd == "delete", "error": "boom"})
    with pytest.raises(core.LabError, match="Wi-Fi radios: boom"):
        radios.setup(lab)
    assert calls == ["setup", "delete"]


def test_a_lab_without_radios_costs_nothing(monkeypatch):
    lab = fixture_lab()
    for s in lab.nodes.values():
        s.pop("radios"), s.pop("radio_init", None)
    monkeypatch.setattr(radios, "_child", lambda *a, **k: pytest.fail("no child for a lab without radios"))
    assert radios.setup(lab) == "" and radios.after_destroy(lab) == ""
    assert radios.MODULE not in core.kernel_needs(lab)


def test_post_deploy_hands_out_the_radios(monkeypatch, tmp_path):
    lab = fixture_lab()
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "wait_ready", lambda l: None)
    from pyite import history, traffic
    monkeypatch.setattr(history, "clear", lambda l: None)
    monkeypatch.setattr(history, "ensure", lambda l: None)
    monkeypatch.setattr(traffic, "start", lambda l: None)
    seen = []
    monkeypatch.setattr(radios, "setup", lambda l: seen.append(l.id) or "")
    assert core.post_deploy(lab, force=True)
    assert seen == ["radios-lab"]


def test_after_destroy_reports_only_this_labs_leftovers(monkeypatch, tmp_path):
    lab = fixture_lab()
    monkeypatch.delenv(core.PREFIX_ENV, raising=False)
    monkeypatch.setattr(radios, "DEBUGFS", tmp_path)
    (tmp_path / "nf-radios-lab-other-0").mkdir()      # not one of this lab's names
    monkeypatch.setattr(radios, "leftover", lambda prefix, debugfs=tmp_path: sorted(
        d.name for d in tmp_path.iterdir() if d.name.startswith(prefix)))
    assert radios.after_destroy(lab, wait=0) == ""
    (tmp_path / f"{lab.container('ap1')}-0").mkdir()
    assert f"{lab.container('ap1')}-0" in radios.after_destroy(lab, wait=0)


def test_leftover_reads_debugfs(tmp_path):
    (tmp_path / "nf-a-ap1-0").mkdir()
    (tmp_path / "phy0").mkdir()
    assert radios.leftover("nf-a-", tmp_path) == ["nf-a-ap1-0"]
    assert radios.leftover("nf-a-", tmp_path / "missing") == []


# ---------------------------------------------------------------- capture points


def test_a_live_card_may_watch_a_radio():
    sb = {"title": "Handshake", "live": {"link": "sensor:mon0"}}
    assert any("is not a link endpoint" in e for e in core.show_errors(sb, {"sensor"}, {}, set()))
    assert not core.show_errors(sb, {"sensor"}, {}, set(), frozenset({"sensor:mon0"}))
