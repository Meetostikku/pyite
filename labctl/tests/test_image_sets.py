"""Image sets (Gitea #1487): images.yaml sets:, install.sh --areas, and labs that need a left-out set."""
import subprocess
import sys
from pathlib import Path

import pytest
import yaml

from pyite import core, imagesets

REPO = Path(__file__).resolve().parents[2]
SETTINGS_PY = REPO / "scripts/pyite-settings.py"


@pytest.fixture
def spec():
    return imagesets.load()


def test_every_image_has_a_known_set(spec):
    sets = set(spec["sets"])
    assert imagesets.required(spec) == {"networking"}
    for b, s in spec["builds"].items():
        assert s in sets, f"builds: {b} names unknown set {s}"
        assert (REPO / "images" / b / "Dockerfile").exists(), f"builds: {b} has no images/{b}/Dockerfile"
    for k, v in spec["kinds"].items():
        if v.get("pull", True) is not False:
            assert v.get("set") in sets, f"pulled kind {k} needs a set:"
    for s, v in spec["sets"].items():
        assert set(v.get("needs") or []) <= sets, s


def test_builds_come_after_their_bases(spec):
    order = list(spec["builds"])
    for b in order:
        for base in imagesets._bases(REPO, b):
            assert base in spec["builds"] and order.index(base) < order.index(b), f"{b} starts FROM pyite/{base}"


def test_default_is_everything_but_the_default_off_sets(spec):
    off = imagesets.sets_off({}, spec)
    assert off == imagesets.default_off(spec) == {"opensearch"}   # the user, Dec 24: an optional install part
    p = imagesets.plan(spec, off)
    assert p["build"] == [b for b, s in spec["builds"].items() if s not in off]
    assert {i for i, _ in p["pull"]} == {v["image"] for v in spec["kinds"].values() if v.get("pull", True) is not False}
    s = imagesets.choose({}, spec, add="opensearch")              # --add-areas opensearch: kept in sets_on
    assert s == {"sets_on": ["opensearch"]} and imagesets.sets_off(s, spec) == set()
    assert imagesets.plan(spec, set())["build"][-2:] == ["opensearch", "opensearch-dashboards"]
    assert imagesets.choose(s, spec, drop="opensearch") == {}     # back to the default
    assert imagesets.choose({}, spec, areas="all") == {"sets_on": ["opensearch"]}   # all means every set
    assert "opensearch" in imagesets.sets_off(imagesets.choose({}, spec, areas="linux"), spec)


def test_a_left_out_set_is_not_built_but_a_needed_base_is(spec):
    s = imagesets.choose({}, spec, areas="cybersecurity")
    off = imagesets.sets_off(s, spec)
    assert "linux" not in off           # cybersecurity needs linux
    assert {"automation", "telephony", "containers", "srlinux", "vmguest"} <= off
    p = imagesets.plan(spec, off, set(s.get("kinds_off") or []))
    assert "webapp" in p["build"] and "linux" in p["build"] and "auto" not in p["build"] and "vmguest" not in p["build"]
    assert p["pull"] == []              # SR Linux and valkey are left out
    # a base whose own set is out is still built for an image that starts FROM it
    p = imagesets.plan({**spec, "builds": {**spec["builds"], "linux": "automation"}}, {"automation"})
    assert "linux" in p["build"]


def test_srlinux_and_vmguest_stay_in_kinds_off(spec):
    s = imagesets.choose({}, spec, drop="srl,vm")
    assert s == {"kinds_off": ["srl", "vm"]}
    assert imagesets.sets_off({"kinds_off": ["srl"]}, spec) == {"srlinux", "opensearch"}
    assert imagesets.choose(s, spec, add="all") == {"sets_on": ["opensearch"]}


def test_validate_checks_the_sets(spec):
    assert imagesets.lint(spec) == []
    bad = {**spec, "sets": {**spec["sets"], "networking": {**spec["sets"]["networking"], "default": "off"},
                            "telephony": {**spec["sets"]["telephony"], "default": "on", "colour": 1},
                            "linux": {**spec["sets"]["linux"], "needs": ["opensearch"]}}}
    errs = "\n".join(imagesets.lint(bad))
    assert "networking: a required set can't be default: off" in errs
    assert "telephony: default: must be off" in errs and "telephony: unknown field colour" in errs
    assert "linux: needs opensearch, which is default: off" in errs


def test_choices_that_cannot_be(spec):
    with pytest.raises(imagesets.SetError, match="every install has it"):
        imagesets.choose({}, spec, drop="networking")
    with pytest.raises(imagesets.SetError, match="needs it"):
        imagesets.choose({}, spec, drop="linux")
    with pytest.raises(imagesets.SetError, match="no image set 'nope'"):
        imagesets.choose({}, spec, areas="nope")
    assert imagesets.names(spec, "voip k8s,infrastructure") == {"telephony", "containers", "linux"}


def run(f, *args):
    return subprocess.run([sys.executable, str(SETTINGS_PY), str(f), *args], capture_output=True, text=True)


def test_settings_script_sets_and_plan(tmp_path):
    f = tmp_path / "settings.yaml"
    assert run(f, "sets", "--areas", "telephony").returncode == 0
    s = yaml.safe_load(f.read_text())
    assert "linux" in s["sets_off"] and s["kinds_off"] == ["srl", "vm"]
    plan = [ln.split()[:2] for ln in run(f, "plan").stdout.split("\n") if ln]
    assert ["build", "voip"] in plan and ["build", "linux"] not in plan
    assert "Image sets: 2 of" in run(f).stdout
    assert run(f, "sets", "--add=linux").returncode == 0
    assert "linux" not in yaml.safe_load(f.read_text())["sets_off"]
    r = run(f, "sets", "--drop", "networking")
    assert r.returncode == 2 and "every install has it" in r.stderr


def test_install_and_up_pass_areas_through():
    install = (REPO / "scripts/install.sh").read_text()
    assert "--areas) AREAS=" in install and "--add-areas) ADD_AREAS=" in install
    assert '"$SETTINGS" sets' in install and '"$SETTINGS" plan' in install
    up = (REPO / "vm/up.sh").read_text()
    assert 'INSTALL_ARGS+=(--areas "$AREAS")' in up and 'INSTALL_ARGS+=(--add-areas "$ADD_AREAS")' in up
    ps = (REPO / "vm/up.ps1").read_text()
    assert '"--add-areas"' in ps and "[string]$AddAreas" in ps


@pytest.fixture
def left_out(tmp_path, monkeypatch):
    f = tmp_path / "settings.yaml"
    f.write_text(yaml.safe_dump({"sets_off": ["telephony"], "rerun": 'cd "/r" && ./vm/up.sh'}))
    monkeypatch.setattr(core, "SETTINGS", f)
    monkeypatch.setattr(core, "_SETTINGS", (None, {}))
    return f


def voip_lab():
    return next(l for l in core.all_labs() if not l.reading
                and any(n.get("image") == "pyite/voip:latest" for n in l.nodes.values()))


def test_a_lab_needing_a_left_out_set_is_listed_greyed_and_wont_start(left_out):
    lab = voip_lab()
    assert lab in core.all_labs()                 # listed, not hidden
    assert core.sets_missing(lab) == ["telephony"]
    assert lab.summary()["not_installed"] == ["telephony"]
    with pytest.raises(core.LabError, match=r"telephony .*\./vm/up\.sh --add-areas telephony"):
        core.deploy(lab)
    other = next(l for l in core.all_labs() if not l.reading and all(n.get("kind") == "frr" for n in l.nodes.values()))
    assert core.sets_missing(other) == []


def test_add_command_follows_the_installer(left_out):
    assert core.sets_add_cmd(["containers"]) == 'cd "/r" && ./vm/up.sh --add-areas containers'
    left_out.write_text(yaml.safe_dump({"sets_off": ["telephony"], "rerun": "powershell -File 'C:\\up.ps1'"}))
    assert core.sets_add_cmd(["telephony"]).endswith("up.ps1' -AddAreas telephony")
    left_out.write_text(yaml.safe_dump({"sets_off": ["telephony"]}))
    assert core.sets_add_cmd(["telephony"]).endswith("scripts/install.sh --add-areas telephony")


def test_nothing_left_out_by_default(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "SETTINGS", tmp_path / "none.yaml")
    assert core.sets_off() == {"opensearch"} and core.sets_missing(voip_lab()) == []
    lab = core.find_lab("syslog-opensearch")      # the optional set's lab: greyed, with the command that adds it
    assert core.sets_missing(lab) == ["opensearch"]
    assert core.sets_note(["opensearch"]).endswith("--add-areas opensearch")


def test_up_passes_areas_to_install(tmp_path):
    from test_sizes import install_call, up
    (tmp_path / "a").mkdir(); (tmp_path / "b").mkdir()
    r, calls = up(tmp_path / "a", "--areas", "linux,automation")
    assert r.returncode == 0, r.stderr
    assert install_call(calls)[:2] == ["--size", "M"] and "--areas linux,automation" in " ".join(install_call(calls))
    # an existing VM: --add-areas asks nothing, even "in a terminal", and passes only itself
    r, calls = up(tmp_path / "b", "--add-areas", "containers", exists=True, answers=[""])
    assert r.returncode == 0, r.stderr
    assert "PYITE setup" not in r.stdout and install_call(calls) == ["--add-areas", "containers"]


def test_up_asks_for_areas(tmp_path):
    """Question 4 (the user, Dec 23): numbered optional sets, Enter keeps everything; the answer becomes --areas,
    with srlinux kept when the lab versions are Mixed."""
    from test_sizes import up
    (tmp_path / "a").mkdir(); (tmp_path / "b").mkdir(); (tmp_path / "c").mkdir()
    r, _ = up(tmp_path / "a", "--dry-run", "--size", "M", "--no-vscode", answers=["", ""])
    assert r.returncode == 0, r.stderr
    assert "4. Areas" in r.stdout and "networking" in r.stdout and "srlinux" not in r.stdout.split("4. Areas")[1].split("Summary")[0]
    assert "--areas" not in r.stdout.split("would:")[1]          # Enter: everything, nothing passed
    assert "Enter = everything except opensearch (3.4 GB, add with --areas/--add-areas opensearch)" in r.stderr
    assert "  [" not in r.stdout.split("4. Areas")[1].splitlines()[0]   # a new VM: no "now leaves out"
    lines = r.stdout.split("4. Areas")[1].splitlines()
    n = next(l for l in lines if ") linux " in l).split(")")[0].split()[-1]
    r, _ = up(tmp_path / "b", "--dry-run", "--size", "M", "--no-vscode", answers=["", n])
    assert "install.sh --with-srlinux --size M --areas linux,srlinux" in r.stdout
    r, _ = up(tmp_path / "c", "--dry-run", "--size", "M", "--no-vscode", "--no-srlinux", answers=[n])
    assert "--no-srlinux --size M --areas linux" in r.stdout and "srlinux," not in r.stdout


def test_up_ps1_lists_the_optional_sets_as_images_yaml_does(spec):
    """up.ps1 runs alone on Windows (no repo beside it), so question 4's sets are copied into it."""
    import re
    text = (REPO / "vm/up.ps1").read_text()
    rows = re.findall(r'@\{Name = "([\w-]+)"; GB = "([\d.]+)"; Title = "([^"]*)"(; Off = \$true)?\}', text)
    want = [(k, str(v["size"]), v["title"], "; Off = $true" if k in imagesets.default_off(spec) else "")
            for k, v in spec["sets"].items() if not v.get("required") and k != "srlinux"]
    assert rows == want
    assert text.isascii()
