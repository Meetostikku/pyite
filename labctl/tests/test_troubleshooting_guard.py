"""Every troubleshooting lab is caught by one rule, not an id suffix (Gitea #73)."""
from pyite import core


def _labs():
    return {l.id: l for l in core.all_labs()}


def test_all_troubleshooting_labs_are_caught():
    labs = _labs()
    for lab_id in ("ospf-troubleshooting", "ospf-troubleshooting-frr", "inet-troubleshooting-2",
                   "tshoot-method", "tshoot-mtu-blackholes", "tshoot-asymmetry-ecmp", "tshoot-capstone",
                   "wan-troubleshooting", "security-troubleshooting"):
        assert core.is_troubleshooting(labs[lab_id]), lab_id
        assert labs[lab_id].summary()["troubleshooting"] is True


def test_readings_and_other_labs_are_not():
    labs = _labs()
    for lab_id in ("tshoot-primer", "tshoot-reading-mtu-and-pmtud", "ospf-adjacencies-hellos"):
        assert not core.is_troubleshooting(labs[lab_id]), lab_id


def test_no_troubleshooting_lab_has_quizzes_or_play_steps():
    for lab in _labs().values():
        if core.is_troubleshooting(lab):
            text = lab.workbook() or ""   # an FRR version's comes from its base lab
            if not core.is_drill(lab):      # an incident drill may keep quizzes on the process (#1854, ICD §6.7)
                assert "```quiz" not in text, lab.id
