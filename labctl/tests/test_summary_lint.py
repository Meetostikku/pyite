"""Every lesson ends with ## Summary and ### Key terms (WORKBOOK_ICD §4.1, §2.2, 1.43; the textbook pass, Dec 27)."""
import types

from pyite import clabguide, core

RECAP = "## Summary\n\n- a point\n\n### Key terms\n\n| Term | Meaning | Taught in |\n|---|---|---|\n| x | y | Part 1 |\n\n"


def _lab(tmp_path, readme, typ=None, objectives=None):
    (tmp_path / "README.md").write_text(readme)
    data = {"type": typ} if typ else {}
    if objectives:
        data["objectives"] = objectives
    return types.SimpleNamespace(path=tmp_path, data=data, id="t")


def test_lab_recap_before_verify(tmp_path):
    assert core.summary_lint(_lab(tmp_path, "# T\n\n## Part 1\n\n" + RECAP + "## Verify\n\n## Reference\n")) == []


def test_reading_recap_before_check(tmp_path):
    md = "# T\n\n## Background\n\n" + RECAP + "## Check your understanding\n\n## Where you'll see this\n"
    assert core.summary_lint(_lab(tmp_path, md, "reading")) == []


def test_missing_summary_and_key_terms(tmp_path):
    assert "no '## Summary'" in core.summary_lint(_lab(tmp_path, "# T\n\n## Verify\n"))[0]
    assert "no '### Key terms'" in core.summary_lint(_lab(tmp_path, "# T\n\n## Summary\n\n- a\n\n## Verify\n"))[0]


def test_summary_inside_a_fence_does_not_count(tmp_path):
    assert core.summary_lint(_lab(tmp_path, "# T\n\n```md\n## Summary\n### Key terms\n```\n"))


def test_misplaced_summary(tmp_path):
    md = "# T\n\n" + RECAP + "## Background\n\n## Check your understanding\n"
    assert "goes right before" in core.summary_lint(_lab(tmp_path, md, "reading"))[0]


def test_only_a_warning_for_now():
    assert core.SUMMARY_IS_ERROR is False   # an error once every lesson has a recap (ICD 1.43)


def test_guide_lists_objectives(tmp_path):
    lab = _lab(tmp_path, "# T\n", objectives=["Read FRR's best-path reason", "Steer traffic with LOCAL_PREF"])
    out = clabguide._objectives(lab)
    assert out.startswith("**In this lab you will**") and "- Read FRR's best-path reason\n" in out
    assert clabguide._objectives(_lab(tmp_path, "# T\n")) == ""
    tshoot = _lab(tmp_path, "# T\n", objectives=["Find the fault"])
    tshoot.data["troubleshooting"] = True
    assert clabguide._objectives(tshoot) == ""
