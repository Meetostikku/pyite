"""Q69 tooling: labctl validate --strict, the FRR twin-drift lint, and issue.py's lab-id check on titles."""
import importlib.util
import sys
import types
from unittest import mock

import pytest

from pyite import cli, core

TWIN_A = """# Lab

## Scenario

## Part 1 — Hellos

```figure
type: packet
title: Hello packet
```

```show
title: Two routers meet
```

```bash
## not a heading, inside a fence
```

## Verify
"""


def _lab(tmp_path, name, text, twin=None):
    d = tmp_path / name
    d.mkdir()
    (d / "README.md").write_text(text)
    lab = types.SimpleNamespace(id=name, path=d, data={"frr_version": twin} if twin else {}, readme_path=d / "README.md")
    lab.workbook = lambda: lab.readme_path.read_text()
    return lab


def test_twin_outline_skips_fenced_headings_and_reads_figure_and_show_titles():
    heads, titles = core.twin_outline(TWIN_A)
    assert heads == ["Scenario", "Part 1 — Hellos", "Verify"]
    assert titles == ["Hello packet", "Two routers meet"]


def test_matching_twins_are_quiet(tmp_path):
    frr = _lab(tmp_path, "x-frr", TWIN_A.replace("```bash\n", "```bash on:r1\n"))
    srl = _lab(tmp_path, "x", TWIN_A, twin="x-frr")
    assert core.twin_lint(srl, {"x-frr": frr}) == []
    assert core.twin_lint(frr, {"x": srl}) == []   # only the original warns


def test_drifting_twins_name_what_is_missing_on_which_side(tmp_path):
    other = TWIN_A.replace("## Part 1 — Hellos", "## Part 1: hellos").replace(
        "title: Two routers meet", "title: Two FRR routers meet")
    frr = _lab(tmp_path, "x-frr", other)
    srl = _lab(tmp_path, "x", TWIN_A, twin="x-frr")
    w = core.twin_lint(srl, {"x-frr": frr})
    assert len(w) == 2
    assert "## headings" in w[0] and "only in x: 'Part 1 — Hellos'" in w[0] and "only in x-frr: 'Part 1: hellos'" in w[0]
    assert "figure/show titles" in w[1] and "only in x: 'Two routers meet'" in w[1]
    assert "only in x-frr: 'Two FRR routers meet'" in w[1]


def test_same_headings_in_another_order(tmp_path):
    frr = _lab(tmp_path, "x-frr", "## B\n\n## A\n")
    srl = _lab(tmp_path, "x", "## A\n\n## B\n", twin="x-frr")
    assert "different order" in core.twin_lint(srl, {"x-frr": frr})[0]


def test_no_twin_or_no_readme_is_quiet(tmp_path):
    assert core.twin_lint(_lab(tmp_path, "solo", TWIN_A)) == []
    assert core.twin_lint(_lab(tmp_path, "y", TWIN_A, twin="y-frr"), {}) == []


@pytest.fixture
def one_lab(monkeypatch, tmp_path):
    lab = _lab(tmp_path, "x", "# Lab\n")
    lab.nodes, lab.series = [], None
    monkeypatch.setattr(core, "all_labs", lambda include_off=False: [lab])
    monkeypatch.setattr(core, "find_lab", lambda ref: lab)
    monkeypatch.setattr(core, "validate", lambda l: [])
    monkeypatch.setattr(core, "glossary_lint", lambda l, g=None: [])
    monkeypatch.setattr(core, "restart_lint", lambda l: [])
    monkeypatch.setattr(core, "twin_lint", lambda l, labs=None: [])
    monkeypatch.setattr(core, "summary_lint", lambda l: [])
    monkeypatch.setattr(core, "intro_lint", lambda l: [])
    return lab


def _validate(strict):
    return cli.cmd_validate(types.SimpleNamespace(labs=["x"], strict=strict))


def test_strict_fails_only_when_a_warning_is_printed(one_lab, monkeypatch, capsys):
    assert _validate(False) == 0 and _validate(True) == 0
    monkeypatch.setattr(core, "restart_lint", lambda l: ["README line 3: restarts ospfd"])
    assert _validate(False) == 0
    assert _validate(True) == 1
    assert "--strict fails on them" in capsys.readouterr().out


def test_strict_is_a_validate_flag():
    with mock.patch.object(cli, "cmd_validate", return_value=0) as fn, \
            mock.patch.object(sys, "argv", ["labctl", "validate", "--strict", "x"]):
        try:
            cli.main()
        except SystemExit:
            pass
    a = fn.call_args[0][0]
    assert a.strict is True and a.labs == ["x"]


ISSUE_PY = core.REPO / "scripts" / "issue.py"   # the Gitea issue script: not in the public GitHub copy
if ISSUE_PY.exists():
    spec = importlib.util.spec_from_file_location("issue_script", ISSUE_PY)
    issue = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(issue)
needs_issue_py = pytest.mark.skipif(not ISSUE_PY.exists(), reason="scripts/issue.py is in the project's own repository only")
NAMES = {"basics-dhcp", "basics-dhcp-frr", "basics-03-dhcp", "tcp-network-conditions", "bgp-convergence"}


@needs_issue_py
def test_issue_titles_naming_a_known_lab_pass():
    for t in ["basics-dhcp: lease varies", "basics-03-dhcp: alias", "tcp-network-conditions Part 6: numbers",
              "bgp-convergence: series name", "UI: chips overlap", "Q64: link checker", "labctl stop of a series",
              "viewer Results: tile too high", "SR Linux: candidate dirty"]:
        assert issue.lab_ref_problem(t, NAMES) is None, t


@needs_issue_py
def test_issue_titles_naming_an_unknown_lab_are_refused_with_a_suggestion():
    p = issue.lab_ref_problem("basics-dhcpp: lease varies", NAMES)
    assert p and "'basics-dhcpp' is not a lab id" in p and "did you mean basics-dhcp" in p and "--no-lab-check" in p
    assert "did you mean" not in issue.lab_ref_problem("ospf-02: DR text", NAMES)
    assert issue.lab_ref_problem("ospf-02: DR text", None) is None   # labs couldn't load: don't block


@needs_issue_py
def test_issue_new_refuses_before_calling_gitea_and_no_lab_check_bypasses(monkeypatch):
    monkeypatch.setattr(issue, "known_lab_names", lambda: NAMES)
    calls = []
    monkeypatch.setattr(issue, "api", lambda *a, **k: calls.append(a) or {"number": 1, "html_url": "u"})
    a = types.SimpleNamespace(title="basics-dhcpp: x", body="", body_file=None, label=None, milestone=None,
                              no_lab_check=False)
    with pytest.raises(SystemExit) as e:
        issue.cmd_new(a)
    assert "did you mean basics-dhcp" in str(e.value) and calls == []
    a.no_lab_check = True
    issue.cmd_new(a)
    assert calls and calls[0][0] == "POST"


@needs_issue_py
def test_issue_lab_names_load_from_the_repo():
    names = issue.known_lab_names()
    assert names is None or {"basics-dhcp", "basics-dhcp-frr"} <= names
