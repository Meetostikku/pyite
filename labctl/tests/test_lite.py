"""Lite browser copies (labctl/pyite/lite.py): the parent, the subset rule, browser blocks, vm-only reasons, drift.
Fixtures only: small topologies written to tmp_path, light stand-ins for a Lab. No lab runs."""
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

from pyite import clabsrc, lite

REPO = Path(__file__).resolve().parents[2]

FULL = """name: demo
topology:
  nodes:
    r1:
      labels: {nf-kind: frr}
      binds: [configs/r1.conf:/etc/pyite/start.conf:ro]
    r2:
      labels: {nf-kind: frr}
      binds: [configs/r2.conf:/etc/pyite/start.conf:ro]
    r3:
      labels: {nf-kind: frr}
      binds: [configs/r3.conf:/etc/pyite/start.conf:ro]
    h1:
      labels: {nf-kind: host}
      binds: [configs/h1.sh:/pyite-init.sh:ro]
  links:
  - endpoints: [r1:eth1, r2:eth1]
  - endpoints: [r2:eth2, r3:eth1]
  - endpoints: [h1:eth1, r1:eth2]
"""

LITE = """name: demo-browser
pyite:
  lite_of: demo.clab.yml
  parent_sha: {sha}
topology:
  nodes:
    r1:
      labels: {{nf-kind: frr}}
      binds: [configs/r1.conf:/etc/pyite/start.conf:ro]
    {r2}:
      labels: {{nf-kind: {kind}}}
      binds: [configs/{cfg}:/etc/pyite/start.conf:ro]
    h1:
      labels: {{nf-kind: host}}
      binds: [configs/h1.sh:/pyite-init.sh:ro]
  links:
  - endpoints: [r1:eth1, {r2}:eth1]
  - endpoints: [h1:eth1, r1:eth2]
"""


def make(tmp_path, readme="# Demo\n", checks=None, lite_text=None, **kw):
    d = tmp_path / "demo"
    (d / "configs").mkdir(parents=True)
    (d / "configs" / "r1.conf").write_text("interface eth1\n ip address 10.0.12.1/24\n")
    (d / "configs" / "r2.conf").write_text("interface eth1\n ip address 10.0.12.2/24\n")
    (d / "configs" / "r3.conf").write_text("interface eth1\n ip address 10.0.23.3/24\n")
    (d / "configs" / "h1.sh").write_text("ip addr add 192.168.1.10/24 dev eth1\n")
    (d / "configs" / "r2-lite.conf").write_text("interface eth1\n ip address 10.0.12.2/24\n")
    (d / "configs" / "r2-bad.conf").write_text("interface eth1\n ip address 10.9.9.2/24\n")
    full = d / "demo.clab.yml"
    full.write_text(FULL)
    (d / "README.md").write_text(readme)
    if lite_text is not False:
        args = {"sha": lite.sha(full), "r2": "r2", "kind": "frr", "cfg": "r2.conf", **kw}
        (d / "demo.browser.yml").write_text((lite_text or LITE).format(**args))
    nodes = clabsrc.topology(full)["nodes"]
    return SimpleNamespace(id="demo", path=d, clab_source=full, cfg_dir=d / "configs", nodes=nodes,
                           data={"checks": checks or []}, readme_path=d / "README.md")


def test_clean_lite_copy(tmp_path):
    lab = make(tmp_path)
    assert lite.path(lab) == lab.path / "demo.browser.yml"
    assert lite.errors(lab) == []
    assert lite.warnings(lab) == []
    assert set(lite.topology(lab)["nodes"]) == {"r1", "r2", "h1"}


def test_lite_file_is_not_a_second_topology(tmp_path):
    lab = make(tmp_path)
    assert clabsrc.find(lab.path) == lab.clab_source   # still exactly one *.clab.yml


def test_own_config_with_the_same_addresses_is_fine(tmp_path):
    assert lite.errors(make(tmp_path, cfg="r2-lite.conf")) == []


def test_subset_rules(tmp_path):
    errs = lite.errors(make(tmp_path, r2="r9"))
    assert any("node r9 isn't in demo.clab.yml" in e for e in errs)
    errs = lite.errors(make(tmp_path / "b", kind="host"))
    assert any("node r2 is kind host, but frr" in e for e in errs)
    errs = lite.errors(make(tmp_path / "c", cfg="r2-bad.conf"))
    assert any("node r2 sets 10.9.9.2/24" in e for e in errs)


def test_parent_must_be_named(tmp_path):
    lab = make(tmp_path, lite_text=LITE.replace("lite_of: demo.clab.yml", "lite_of: other.clab.yml"))
    assert any("lite_of must name its full parent" in e for e in lite.errors(lab))
    lab = make(tmp_path / "b", lite_text=LITE.replace("  parent_sha: {sha}\n", ""))
    assert any("parent_sha missing" in e for e in lite.errors(lab))


def test_drift_is_a_warning(tmp_path):
    lab = make(tmp_path)
    lab.clab_source.write_text(FULL + "# r3 moved\n")
    assert lite.errors(lab) == []
    w = lite.warnings(lab)
    assert len(w) == 1 and "changed since this lite copy was checked" in w[0]


def test_browser_block_needs_a_lite_copy(tmp_path):
    text = "# Demo\n<!-- only: browser -->\nThis version uses 2 routers instead of 3.\n<!-- /only -->\n"
    assert lite.errors(make(tmp_path, readme=text)) == []
    errs = lite.errors(make(tmp_path / "b", readme=text, lite_text=False))
    assert any("only: browser --> block needs a lite copy" in e for e in errs)


def test_vm_only_needs_a_reason(tmp_path):
    ok = {"name": "line rate", "node": "h1", "cmd": "iperf3", "vm-only": "line-rate iperf3 needs the full VM"}
    bad = {"name": "big table", "node": "r1", "cmd": "x", "vm-only": ""}
    errs = lite.errors(make(tmp_path, checks=[ok, bad]))
    assert errs == ["check 2 (big table): vm-only needs its reason, e.g. "
                    "vm-only: \"line-rate iperf3; the browser copy limits it to 1 Mbit/s\""]
    errs = lite.errors(make(tmp_path / "b", checks=[ok], lite_text=False))
    assert any("vm-only only means something in a lab with a lite copy" in e for e in errs)


def test_no_lite_copy_no_errors(tmp_path):
    assert lite.errors(make(tmp_path, lite_text=False)) == []
    assert lite.warnings(make(tmp_path / "b", lite_text=False)) == []


def test_lite_sha_script(tmp_path):
    lab = make(tmp_path)
    lab.clab_source.write_text(FULL + "# r3 moved\n")
    f = lab.path / "demo.browser.yml"
    before = f.read_text()
    r = subprocess.run([sys.executable, str(REPO / "scripts" / "dev" / "lite-sha.py"), str(f)], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    assert lite.warnings(lab) == []
    old_sha = before.split("parent_sha: ")[1].split("\n")[0]
    assert f.read_text() == before.replace(old_sha, lite.sha(lab.clab_source))   # only the hash changed


def test_target_switch_loads_the_lite_copy(tmp_path):
    from pyite import loader
    lab = make(tmp_path)
    data = {}
    loader._clab_source(data, lab.path)
    assert set(data["topology"]["nodes"]) == {"r1", "r2", "r3", "h1"} and "_lite" not in data   # vm: the full lab
    lite.use("browser")
    try:
        data = {}
        loader._clab_source(data, lab.path)
        assert set(data["topology"]["nodes"]) == {"r1", "r2", "h1"}
        assert data["_clab"] == str(lab.clab_source) and data["_lite"].endswith("demo.browser.yml")
        checks = [{"name": "a"}, {"name": "b", "vm-only": "line rate"}]
        assert lite.for_target(checks) == [{"name": "a"}]
    finally:
        lite.use("vm")
    assert lite.for_target(checks) == checks


def test_lite_copy_keeps_the_parents_layout(tmp_path):
    import json
    from pyite import loader
    lab = make(tmp_path)
    (lab.path / "demo.clab.yml.annotations.json").write_text(json.dumps(
        {"nodeAnnotations": [{"id": "r1", "position": {"x": 10, "y": 20}}, {"id": "r3", "position": {"x": 5, "y": 5}}]}))
    lite.use("browser")
    try:
        data = {}
        loader._clab_source(data, lab.path)
    finally:
        lite.use("vm")
    assert data["topology"]["nodes"]["r1"]["pos"] == [10, 20] and "pos" not in data["topology"]["nodes"]["r2"]
