"""Version blocks: one README for a lab and its FRR version (vblocks.py, cleanup step 5). No lab runs."""
from pyite import vblocks as vb

DOC = """# Lab

Shared.
<!-- only: srl -->
`r1` runs SR Linux.
<!-- /only -->
<!-- only: frr -->
`r1` runs FRR.
<!-- /only -->
```on:r1
show x
```
End."""


def test_render_keeps_one_version():
    assert vb.render(DOC, "srl") == "# Lab\n\nShared.\n`r1` runs SR Linux.\n```on:r1\nshow x\n```\nEnd."
    assert vb.render(DOC, "frr") == "# Lab\n\nShared.\n`r1` runs FRR.\n```on:r1\nshow x\n```\nEnd."
    assert vb.render("no blocks\n", "frr") == "no blocks\n"
    assert vb.lint(DOC) == []
    assert vb.block_lines(DOC) == {"srl": 1, "frr": 1}


def test_lint_rules():
    assert "never closed" in vb.lint("<!-- only: frr -->\nx")[0]
    assert "no nesting" in vb.lint("<!-- only: frr -->\n<!-- only: srl -->\n<!-- /only -->")[0]
    assert "no open block" in vb.lint("<!-- /only -->")[0]
    assert "unknown block" in vb.lint("<!-- only: junos -->\n<!-- /only -->")[0]
    assert "alone on its line" in vb.lint("text <!-- only: frr -->")[0]
    assert any("inside a fenced block" in e for e in vb.lint("```\n<!-- only: frr -->\n```\n<!-- /only -->"))


def test_merge_is_lossless_and_keeps_fences_whole():
    a = "T\n\nsame\nsrl line\n```yaml\nk: 1\nshared: x\n```\ntail"
    b = "T\n\nsame\nfrr line\n```yaml\nk: 2\nshared: x\n```\ntail\nmore"
    m = vb.merge(a, b)
    assert vb.render(m, "srl") == a and vb.render(m, "frr") == b
    assert vb.lint(m) == []
    assert vb.merge(a, a) == a


def test_an_frr_version_without_a_readme_renders_its_base(tmp_path):
    from pyite import core
    base, twin = tmp_path / "base", tmp_path / "twin"
    base.mkdir(); twin.mkdir()
    (base / "README.md").write_text(DOC)
    b = core.load_lab_data(base, {"id": "x", "title": "X"})
    t = core.load_lab_data(twin, {"id": "x-frr", "title": "X", "variant": "frr", "variant_of": "x",
                                  "_readme_from": str(base)})
    assert b.workbook() == vb.render(DOC, "srl") and t.workbook() == vb.render(DOC, "frr")
    assert t.readme_path == base / "README.md" and "<!--" not in t.readme()
    (twin / "README.md").write_text("own")   # a copy left beside the blocks: validate says so
    assert any("remove this copy" in e for e in core.version_block_errors(t))


def test_messages_point_at_the_base_readme_line():
    src = vb.source_lines(DOC, "frr")
    assert DOC.split("\n")[src[3] - 1] == "`r1` runs FRR."
    out = vb.point_at_source(["README line 4: x"], DOC, "frr", "lab-a")
    assert out == [f"README.md of lab-a line {src[3]}: x"]


def test_nothing_reads_a_lab_readme_but_lab_workbook():
    # every reader goes through Lab.workbook(), so version blocks are rendered everywhere; the places listed here
    # write a README, decide which file is the source, or work on the raw file on purpose
    import re
    import subprocess
    from pathlib import Path
    repo = Path(__file__).resolve().parents[2]
    allowed = {"labctl/pyite/builder.py", "labctl/pyite/scaffold.py", "labctl/pyite/core.py", "labctl/pyite/cli.py",
               "labctl/pyite/validation.py", "labctl/pyite/vblocks.py", "scripts/dev/narrate.py", "scripts/figure-markers.py",
               "scripts/dev/migrate-uids.py", "scripts/dev/merge-twins.py"}
    hits = subprocess.run(["git", "grep", "-l", '"README.md"', "--", "labctl/pyite/*.py", "scripts/*.py", "scripts/**/*.py"],
                          cwd=repo, capture_output=True, text=True).stdout.split()
    assert sorted(set(hits) - allowed) == []
    assert re.search(r"def workbook\(self\b", (repo / "labctl/pyite/core.py").read_text())


TARGET_DOC = """# Lab
Shared.
<!-- only: vm -->
Eight routers.
<!-- /only -->
<!-- only: browser -->
This version uses 4 routers instead of 8.
<!-- /only -->
<!-- only: frr -->
All FRR.
<!-- /only -->
End."""


def test_render_by_target():
    assert vb.render(TARGET_DOC, "frr") == "# Lab\nShared.\nEight routers.\nAll FRR.\nEnd."
    assert vb.render(TARGET_DOC, "frr", "browser") == "# Lab\nShared.\nThis version uses 4 routers instead of 8.\nAll FRR.\nEnd."
    assert vb.render(TARGET_DOC, "srl", "browser") == "# Lab\nShared.\nThis version uses 4 routers instead of 8.\nEnd."
    assert vb.lint(TARGET_DOC) == []
    assert vb.has_target_blocks(TARGET_DOC) and not vb.has_target_blocks(DOC)
    assert vb.block_lines(TARGET_DOC) == {"srl": 0, "frr": 1}   # target blocks aren't drift to unify
    assert vb.source_lines(TARGET_DOC, "frr", "browser") == [1, 2, 7, 10, 12]
