"""Every lesson opens with ## Introduction (WORKBOOK_ICD §4.1, §2.2, 1.44; user, Jan 1)."""
import types

from pyite import core


def _lab(tmp_path, readme, typ=None):
    (tmp_path / "README.md").write_text(readme)
    return types.SimpleNamespace(path=tmp_path, data={"type": typ} if typ else {}, id="t")


def test_intro_first_passes(tmp_path):
    md = "# T\n\n## Introduction\n\nWhy.\n\n## Before you start\n\n## Scenario\n\n## Part 1\n"
    assert core.intro_lint(_lab(tmp_path, md)) == []


def test_missing_intro(tmp_path):
    assert "no '## Introduction'" in core.intro_lint(_lab(tmp_path, "# T\n\n## Scenario\n\n## Background\n"))[0]


def test_intro_not_first(tmp_path):
    md = "# T\n\n## Before you start\n\n## Introduction\n"
    assert "goes first, before '## Before you start'" in core.intro_lint(_lab(tmp_path, md, "reading"))[0]


def test_intro_inside_a_fence_does_not_count(tmp_path):
    assert core.intro_lint(_lab(tmp_path, "# T\n\n```md\n## Introduction\n```\n\n## Scenario\n"))


def test_no_play_or_show_in_intro(tmp_path):
    md = "# T\n\n## Introduction\n\n```show\ntitle: x\n```\n\n## Part 1\n\n```play\nsay: hi\n```\n"
    assert "has a ```show block" in core.intro_lint(_lab(tmp_path, md))[0]


def test_only_a_warning_for_now():
    assert core.INTRO_IS_ERROR is False   # an error once the sweep has given every lesson one (ICD 1.44)
