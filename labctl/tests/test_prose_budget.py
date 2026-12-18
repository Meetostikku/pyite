"""The workbook word budget counts list items as prose (user, 2026-12-11, Q59/Q63/Q68), and
`labctl validate` and scripts/review-labs.py count with the same function."""
import importlib.util
import types
from pathlib import Path

from pyite import core

README = """# Title

## Scenario

One two three four five.

- alpha beta gamma
  delta epsilon
- zeta eta
1. theta iota
2) kappa

| a | b |
|---|---|
| table words do not count |

> a quote does not count

```console
code does not count
```

<details class="deeper"><summary>Going deeper: folded</summary>

folded words do not count

</details>

### A heading does not count
Text right under a heading counts.

## Reference

- [RFC 1](https://example.org): the reference list does not count
"""


def test_list_items_count_and_the_rest_is_left_out():
    blocks = core.prose_blocks(README)
    assert blocks == [
        "One two three four five.",
        "alpha beta gamma delta epsilon",
        "zeta eta",
        "theta iota",
        "kappa",
        "Text right under a heading counts.",
    ]
    assert core.prose_words(README) == 5 + 5 + 2 + 2 + 1 + 6


def test_emphasis_is_not_a_list_marker():
    assert core.prose_blocks("**Task 1.** Do it.\n*Note* this.") == ["**Task 1.** Do it. *Note* this."]


def test_a_list_after_a_lead_in_line_counts_each_item():
    assert core.prose_blocks("Steps:\n- one\n- two three") == ["Steps:", "one", "two three"]


def test_a_second_paragraph_in_an_item_is_its_own_block():
    assert core.prose_blocks("- first part\n\n  second part") == ["first part", "second part"]


def _lab(tmp_path, readme, series=None):
    (tmp_path / "README.md").write_text(readme)
    return types.SimpleNamespace(id="x", data={}, series=series, path=tmp_path, links=[], nodes={})


def test_validate_flags_a_series_step_over_budget_in_lists(tmp_path):
    words = " ".join(["word"] * 100)
    readme = "# T\n\n## Scenario\n\n" + "\n".join(f"- {words}" for _ in range(26)) + "\n"
    lab = _lab(tmp_path, readme, series={"id": "s"})
    errs = core.validate_workbook(lab)
    assert any(f"{26 * 100} words of prose; the budget is {core.SERIES_BUDGET}" in e for e in errs)


def test_validate_applies_the_paragraph_limit_to_each_list_item(tmp_path):
    long_item = "- " + " ".join(["word"] * (core.PARA_MAX + 1)) + "\n"
    short_items = "".join("- " + " ".join(["word"] * 100) + "\n" for _ in range(3))
    errs = core.validate_workbook(_lab(tmp_path, "# T\n\n" + long_item, series={"id": "s"}))
    assert any(f"{core.PARA_MAX + 1}-word paragraph" in e for e in errs)
    errs = core.validate_workbook(_lab(tmp_path, "# T\n\n" + short_items, series={"id": "s"}))
    assert not any("-word paragraph" in e for e in errs)


def test_review_labs_counts_the_same_way(tmp_path, monkeypatch):
    path = Path(__file__).resolve().parents[2] / "scripts" / "review-labs.py"
    spec = importlib.util.spec_from_file_location("review_labs", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    (tmp_path / "README.md").write_text(README)
    lab = types.SimpleNamespace(id="x", path=tmp_path, series=None, reading=False, data={})
    monkeypatch.setattr(mod.core, "find_lab", lambda _id: lab)
    monkeypatch.setattr(mod.core, "validate", lambda _lab: [])
    monkeypatch.setattr(mod.core, "glossary_lint", lambda _lab, _g: [])
    r = mod.static("x", {})
    assert r["facts"]["words of prose"] == core.prose_words(README)
