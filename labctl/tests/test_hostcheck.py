"""labctl start's check of the VM's kernel settings (Gitea #250): one list, read by install.sh and labctl."""
import re

from pyite import core, hostcheck


def test_install_sh_installs_the_same_files_labctl_checks():
    sh = (core.REPO / "scripts" / "install.sh").read_text()
    assert '"$REPO/scripts/host/90-pyite.conf" /etc/sysctl.d/90-pyite.conf' in sh
    assert '"$REPO/scripts/host/pyite-modules.conf" /etc/modules-load.d/pyite.conf' in sh
    # no second copy of the lists inline in install.sh, which could drift
    assert not re.search(r"cat\s*>\s*/etc/(sysctl\.d|modules-load\.d)/", sh)
    for k in hostcheck.wanted_sysctls():
        assert k not in sh, f"{k} is written in install.sh as well as scripts/host/90-pyite.conf"


def test_the_lists_parse():
    want = hostcheck.wanted_sysctls()
    assert want["net.core.fb_tunnels_only_for_init_net"] == "1"   # #130
    assert want["net.ipv4.neigh.default.gc_thresh1"] == "8192"
    assert set(hostcheck.wanted_modules()) >= {"mpls_router", "mpls_iptunnel", "vrf"}
    # the per-lab preflight's modules are all in the host list too, except those labctl loads on demand
    assert {m for _, mods in core.KERNEL_NEEDS.values() for m in mods} - core.ON_DEMAND_MODULES <= set(
        hostcheck.wanted_modules())
    assert "geneve" not in hostcheck.wanted_modules()             # loaded on demand, not at boot (sync2:inspect)


def _proc(tmp_path, values):
    for k, v in values.items():
        f = tmp_path / k.replace(".", "/")
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(f"{v}\n")
    return tmp_path


def test_missing_and_different_sysctls_are_reported(tmp_path):
    want = {"net.core.fb_tunnels_only_for_init_net": "1", "net.ipv4.ip_forward": "1",
            "net.ipv4.neigh.default.gc_thresh1": "8192", "net.mpls.platform_labels": "1048575"}
    proc = _proc(tmp_path, {"net.core.fb_tunnels_only_for_init_net": 0, "net.ipv4.ip_forward": 1,
                            "net.ipv4.neigh.default.gc_thresh1": 16384})   # raised further: fine
    assert hostcheck.missing_sysctls(want, proc) == [
        ("net.core.fb_tunnels_only_for_init_net", "1", "0"), ("net.mpls.platform_labels", "1048575", None)]


def test_a_switch_must_match_exactly(tmp_path):
    proc = _proc(tmp_path, {"net.core.fb_tunnels_only_for_init_net": 2})
    assert hostcheck.missing_sysctls({"net.core.fb_tunnels_only_for_init_net": "1"}, proc)


def test_modules(tmp_path, monkeypatch):
    monkeypatch.setattr(hostcheck, "_builtin", lambda m: m == "vrf")
    (tmp_path / "mpls_router").mkdir()
    assert hostcheck.missing_modules(["mpls_router", "mpls_iptunnel", "vrf"], tmp_path) == ["mpls_iptunnel"]


def test_warning_names_each_setting_and_the_fix():
    out = "\n".join(hostcheck.warnings([("net.core.fb_tunnels_only_for_init_net", "1", "0")], ["mpls_gso"], []))
    assert "net.core.fb_tunnels_only_for_init_net = 1  (now 0)" in out
    assert "sudo modprobe -a mpls_gso" in out
    assert f"{hostcheck.SYSCTL_FILE} /etc/sysctl.d/90-pyite.conf && sudo sysctl -q --system" in out
    assert "install.sh" in out


def test_nothing_missing_prints_nothing():
    assert hostcheck.warnings([], [], []) == []   # [] for AppArmor too: None reads this machine (#1595)


def test_the_check_only_reads():
    src = (core.REPO / "labctl" / "pyite" / "hostcheck.py").read_text()
    assert "subprocess" not in src and "write_text" not in src and "modprobe -a" in src   # printed, never run


def test_install_sh_installs_the_apparmor_include_labctl_checks():   # #867
    sh = (core.REPO / "scripts" / "install.sh").read_text()
    assert f'"$REPO/scripts/host/{hostcheck.APPARMOR_FILE.name}" {hostcheck.APPARMOR_LOCAL}' in sh
    assert f"apparmor_parser -r {hostcheck.APPARMOR_PROFILE}" in sh
    assert hostcheck._lines(hostcheck.APPARMOR_FILE) == ["capability dac_read_search,"]


def test_apparmor_include(tmp_path):
    want, profile, local = tmp_path / "want", tmp_path / "unix-chkpwd", tmp_path / "local"
    want.write_text("# why\ncapability dac_read_search,\n")
    # no profile on this host (not Ubuntu, or AppArmor off): nothing to add
    assert hostcheck.missing_apparmor(want, profile, local) == []
    profile.write_text("profile unix-chkpwd /{,usr/}{,s}bin/unix_chkpwd {}\n")
    assert hostcheck.missing_apparmor(want, profile, local) == ["capability dac_read_search,"]
    local.write_text("  capability dac_read_search,\n")
    assert hostcheck.missing_apparmor(want, profile, local) == []


def test_apparmor_warning_names_the_fix():
    out = "\n".join(hostcheck.warnings([], [], ["capability dac_read_search,"]))
    assert "without: capability dac_read_search," in out
    assert f"{hostcheck.APPARMOR_LOCAL} && sudo apparmor_parser -r {hostcheck.APPARMOR_PROFILE}" in out
    assert hostcheck.warnings([], [], []) == []
