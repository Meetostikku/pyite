"""P09: an install can leave SR Linux out (kinds_off in the host settings file)."""
import subprocess
import sys
from pathlib import Path

import pytest

from pyite import core

REPO = Path(__file__).resolve().parents[2]


@pytest.fixture
def settings(tmp_path, monkeypatch):
    f = tmp_path / "settings.yaml"
    monkeypatch.setattr(core, "SETTINGS", f)
    monkeypatch.setattr(core, "_SETTINGS", (None, {}))
    return f


def srl_lab_ids():
    return {l.id for l in core.all_labs(include_off=True) if any(s.get("kind") == "srl" for s in l.nodes.values())}


def test_no_settings_file_lists_every_lab(settings):
    assert core.kinds_off() == set()
    assert len(core.all_labs()) == len(core.all_labs(include_off=True))


def test_srl_off_hides_srl_labs_but_validate_still_sees_them(settings):
    settings.write_text("kinds_off: [srl]\n")
    srl = srl_lab_ids()
    assert srl, "the course has SR Linux labs"
    shown = {l.id for l in core.all_labs()}
    assert not shown & srl
    assert len(shown) + len(srl) == len(core.all_labs(include_off=True))
    assert all(not core.kinds_missing(l) for l in core.all_labs())


def test_starting_a_left_out_lab_says_why(settings):
    settings.write_text("kinds_off: [srl]\n")
    lab_id = sorted(srl_lab_ids())[0]
    with pytest.raises(core.LabError, match="leaves out"):
        core.find_lab(lab_id)
    with pytest.raises(core.LabError, match="no lab matches"):
        core.find_lab("no-such-lab-anywhere")


def test_frr_lab_still_found_when_srl_off(settings):
    settings.write_text("kinds_off: [srl]\n")
    frr = next(l for l in core.all_labs(include_off=True) if not core.kinds_missing(l) and l.nodes)
    assert core.find_lab(frr.id).id == frr.id


def test_settings_script_turns_srl_off_and_on(tmp_path):
    f = tmp_path / "s.yaml"
    run = lambda *a: subprocess.run([sys.executable, str(REPO / "scripts/pyite-settings.py"), str(f), *a],
                                    capture_output=True, text=True, check=True).stdout
    assert "left out" in run("srl", "off")
    assert "kinds_off:\n- srl" in f.read_text()
    assert "included" in run("srl", "on")
    assert "kinds_off" not in f.read_text()
    assert "included" in run()


def test_frr_only_names_the_way_back_to_mixed(settings):
    settings.write_text("kinds_off: [srl]\n")
    lead, cmd = core.srl_back_parts()        # no installer recorded: install.sh by hand, in the VM
    assert cmd == f"sudo bash {core.REPO}/scripts/install.sh --with-srlinux"
    settings.write_text('kinds_off: [srl]\nrerun: cd "/Users/x/pyite" && ./vm/up.sh\n')
    assert core.srl_back() == 'To add it, run the installer again and choose Mixed: cd "/Users/x/pyite" && ./vm/up.sh'
    lab_id = sorted(srl_lab_ids())[0]
    with pytest.raises(core.LabError, match=r"choose Mixed: cd .*/vm/up\.sh"):
        core.find_lab(lab_id)


def test_frr_series_step_keeps_its_workbook_when_srl_off(settings):
    """#2807: an FRR series step loaded on its own (labctl start <series> --at N) reads its base lab's README,
    even when that base needs SR Linux and this install leaves it out."""
    settings.write_text("kinds_off: [srl]\n")
    steps = [l for l in core.all_labs() if l.series and l.data.get("variant") and not (l.path / "README.md").exists()]
    assert steps, "the course has FRR series steps that read their base lab's README"
    for l in steps:
        alone = core.series_lab(l, l.series["step"])
        assert "_readme_from" not in alone.data          # not indexed: the lookup has to find its base itself
        assert alone.readme_path == l.readme_path != l.path / "README.md", l.id
        assert alone.workbook(), l.id
