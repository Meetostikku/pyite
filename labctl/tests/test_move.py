"""labctl move and the `id:` override (Gitea #1489, ADR-0017 amendment of 2026-12-23).
Fixture trees only, never labs/."""
import io
import subprocess
import tarfile
import textwrap

import pytest

from pyite import checkins, core, move, packs
from pyite.core import LabError
from pyite.uid import new_uid

LAB = "title: {title}\nuid: {uid}\nlevel: foundation\nobjectives: [one]\ntopology:\n  nodes:\n    r1: {{kind: frr}}\n{extra}"


def lab(path, title="A lab", extra=""):
    path.mkdir(parents=True)
    u = new_uid()
    (path / "lab.yaml").write_text(LAB.format(title=title, uid=u, extra=textwrap.dedent(extra)))
    (path / "README.md").write_text(f"# {title}\n")
    return u


def module(path, track, labs, extra=""):
    path.mkdir(parents=True)
    (path / "module.yaml").write_text(f"title: {track} module\nuid: {new_uid()}\ntrack: {track}\n{extra}"
                                      "labs:   # course order\n" + "".join(f"  - {x}\n" for x in labs))


def series(path, steps):
    path.mkdir(parents=True)
    (path / "series.yaml").write_text(f"title: A series\nuid: {new_uid()}\nlevel: foundation\ntopology:\n  nodes:\n"
                                      "    r1: {kind: frr}\nsteps:\n" + "".join(f"  - {s}\n" for s in steps))
    for s in steps:
        (path / s).mkdir()
        (path / s / "lab.yaml").write_text(f"title: step {s}\nuid: {new_uid()}\nobjectives: [one]\n")
        (path / s / "README.md").write_text(f"# {s}\n")


QUESTION = """\
  - q: About {lab}?
    options:
      - right
      - wrong
    lab: {lab}
    why: because
"""

CURRICULUM = """\
# Curriculum

## Modules and labs

### ospf — OSPF in depth

| # | Lab | Title | Level |
|---|---|---|---|
| 1 | `ospf-primer` ✓ | Primer | foundation |
| 2 | `ospf-adjacencies` ✓ | Adjacencies | foundation |
| 3 | `ospf-troubleshooting` ✓ | Troubleshooting | advanced |

### bgp — BGP

| # | Lab | Title | Level |
|---|---|---|---|
| 1 | `bgp-ebgp` ✓ | eBGP | foundation |

## Cyber

### security — Security

| # | Lab | Title | Level |
|---|---|---|---|
| 1 | `sec-threats` ✓ | Threats | foundation |
"""


def reload():
    core._LABS["key"] = None
    core._COURSE["key"] = None
    return core.all_labs(include_off=True)


@pytest.fixture
def tree(tmp_path, monkeypatch):
    labs, packsd = tmp_path / "labs", tmp_path / "packs"
    labs.mkdir(); packsd.mkdir()
    monkeypatch.setattr(core, "LABS_DIR", labs)
    monkeypatch.setattr(core, "PACKS_DIR", packsd)
    monkeypatch.setattr(core, "RUN_DIR", tmp_path / ".run")
    monkeypatch.setattr(checkins, "DIR", labs / "_checkins")
    monkeypatch.delenv("PYITE_PACKS", raising=False)
    (labs / "areas.yaml").write_text("# areas\nareas:\n  - id: networking\n    title: Networking\n"
                                     "    modules: [ospf, bgp, ospf-more]   # in order\n"
                                     "  - id: cyber\n    title: Cyber\n    modules: [security]\n")
    module(labs / "ospf", "ospf", ["primer", "adjacencies", "troubleshooting"], extra="aliases: [06-ospf]\n")
    lab(labs / "ospf" / "primer")
    series(labs / "ospf" / "adjacencies", ["hellos", "dr-bdr"])
    lab(labs / "ospf" / "troubleshooting", extra="aliases: [ospf-07-troubleshooting]\n")
    module(labs / "ospf-frr", "ospf", ["adjacencies"], extra="id_suffix: frr\n")
    series(labs / "ospf-frr" / "adjacencies", ["hellos"])
    module(labs / "bgp", "bgp", ["ebgp"])
    lab(labs / "bgp" / "ebgp")
    module(labs / "bgp-frr", "bgp", ["ebgp"], extra="id_suffix: frr\n")
    lab(labs / "bgp-frr" / "ebgp")
    module(labs / "ospf-more", "ospf", ["extra"])   # a module that keeps the ospf track, as the Dec 20 moves did
    lab(labs / "ospf-more" / "extra")
    module(labs / "security", "sec", ["threats"])
    lab(labs / "security" / "threats")
    ck = labs / "_checkins"
    ck.mkdir()
    (ck / "ospf.yaml").write_text("# Check-in for ospf\nmodule: ospf\nask: 1\npass: 1\nquestions:\n"
                                  + "".join(QUESTION.format(lab=x) for x in
                                            ["ospf-primer", "ospf-troubleshooting", "ospf-adjacencies-hellos", "ospf-primer"]))
    (tmp_path / "docs" / "adr").mkdir(parents=True)
    (tmp_path / "docs" / "CURRICULUM.md").write_text(CURRICULUM)
    (tmp_path / "docs" / "GUIDE.md").write_text("See labs/ospf/troubleshooting/README.md and `ospf-troubleshooting`.\n"
                                                "Not labs/ospf/troubleshooting-two.\n")
    (tmp_path / "docs" / "adr" / "0001-old.md").write_text("It was in labs/ospf/troubleshooting.\n")
    (tmp_path / "CHANGELOG.md").write_text("- labs/ospf/troubleshooting added\n")
    (tmp_path / "videos.yaml").write_text(
        "base: https://videos.example\nlessons:\n  ospf-troubleshooting:\n    - part: 1\n      seconds: 10\n"
        "      video: {key: ospf/troubleshooting/ospf-troubleshooting.part-1.0123456789ab.mp4, bytes: 1, "
        "sha256: \"" + "0" * 64 + "\"}\n")
    reload()
    return tmp_path


def by_id():
    return {l.id: l for l in reload()}


def layout_errors(l):
    core.validate(l)
    return list(l.data["_layout"])


def snapshot(root):
    return {str(f.relative_to(root)): f.read_bytes() for f in root.rglob("*") if f.is_file()}


# ---------------------------------------------------------------- the id override

def test_an_id_override_keeps_the_id_in_a_module_with_another_track(tree):
    f = tree / "labs/bgp/ebgp/lab.yaml"
    f.write_text(f.read_text() + "id: ospf-ebgp\n")
    labs = by_id()
    assert "ospf-ebgp" in labs and "bgp-ebgp" not in labs
    l = labs["ospf-ebgp"]
    assert l.data["_folder_id"] == "bgp-ebgp"
    assert layout_errors(l) == []
    assert core.progress_key("ospf-ebgp") == l.data["uid"]


def test_an_id_override_on_a_series_names_its_steps(tree):
    f = tree / "labs/ospf/adjacencies/series.yaml"
    f.write_text(f.read_text() + "id: adj\n")
    labs = by_id()
    assert {"adj-hellos", "adj-dr-bdr"} <= set(labs)
    assert labs["adj-hellos"].series["id"] == "adj"
    assert layout_errors(labs["adj-hellos"]) == []


@pytest.mark.parametrize("where,value,why", [
    ("labs/ospf/adjacencies/hellos/lab.yaml", "x-hellos", "a series step's id comes from its series"),
    ("labs/bgp/ebgp/lab.yaml", "Bad_Id", "lowercase"),
    ("labs/bgp/ebgp/lab.yaml", "other.ebgp", "only a pack's labs have a dot"),
    ("labs/bgp-frr/ebgp/lab.yaml", "bgp-ebgp", "ends with '-frr'"),
])
def test_a_bad_id_override_is_a_layout_error(tree, where, value, why):
    f = tree / where
    f.write_text(f.read_text() + f"id: {value}\n")
    errs = [e for l in reload() for e in core.validate(l)]
    assert any(why in e for e in errs), errs


def test_an_override_that_takes_another_labs_id_is_a_duplicate(tree):
    f = tree / "labs/bgp/ebgp/lab.yaml"
    f.write_text(f.read_text() + "id: ospf-primer\n")
    reload()
    assert "ospf-primer" in core.DUPLICATES


# ---------------------------------------------------------------- moving a lesson

def test_move_keeps_the_id_writes_the_override_and_updates_the_lists(tree):
    uid = by_id()["ospf-troubleshooting"].data["uid"]
    p = move.plan("ospf-troubleshooting", "bgp")
    move.apply(p)
    assert not (tree / "labs/ospf/troubleshooting").exists()
    y = (tree / "labs/bgp/troubleshooting/lab.yaml").read_text()
    assert "id: ospf-troubleshooting   # kept when it moved" in y
    labs = by_id()
    l = labs["ospf-troubleshooting"]
    assert l.data["uid"] == uid and l.data["module"] == "bgp"
    assert core.progress_key("ospf-troubleshooting") == uid
    assert core.find_lab("ospf-07-troubleshooting").id == "ospf-troubleshooting"   # old aliases stay
    assert "troubleshooting" not in core._yaml(tree / "labs/ospf/module.yaml")["labs"]
    assert core._yaml(tree / "labs/bgp/module.yaml")["labs"] == ["ebgp", "troubleshooting"]
    assert "# course order" in (tree / "labs/bgp/module.yaml").read_text()   # comments stay
    assert all(layout_errors(x) == [] for x in labs.values()), {k: layout_errors(x) for k, x in labs.items()}
    assert not core.LAYOUT


def test_move_to_a_module_with_the_same_track_is_what_a_hand_move_gives(tree):
    before = (tree / "labs/ospf/troubleshooting/lab.yaml").read_text()
    move.apply(move.plan("ospf-troubleshooting", "ospf-more"))
    assert (tree / "labs/ospf-more/troubleshooting/lab.yaml").read_text() == before   # no id: written
    assert core._yaml(tree / "labs/ospf-more/module.yaml")["labs"] == ["extra", "troubleshooting"]
    assert by_id()["ospf-troubleshooting"].data["module"] == "ospf-more"
    p = move.plan("ospf-troubleshooting", "bgp", rename=False)
    assert "would give bgp-troubleshooting" in move.table(p)


def test_moving_back_removes_the_override(tree):
    before = (tree / "labs/ospf/troubleshooting/lab.yaml").read_text()
    move.apply(move.plan("ospf-troubleshooting", "bgp"))
    reload()
    move.apply(move.plan("ospf-troubleshooting", "ospf", after="primer"))
    assert (tree / "labs/ospf/troubleshooting/lab.yaml").read_text() == before
    assert core._yaml(tree / "labs/ospf/module.yaml")["labs"] == ["primer", "troubleshooting", "adjacencies"]


def test_before_and_after_place_it_in_the_new_list(tree):
    move.apply(move.plan("ospf-troubleshooting", "bgp", before="ebgp"))
    assert core._yaml(tree / "labs/bgp/module.yaml")["labs"] == ["troubleshooting", "ebgp"]
    with pytest.raises(LabError, match="not in the list"):
        move.plan("ospf-primer", "bgp", after="nope")


def test_a_new_folder_name_and_refusals(tree):
    move.apply(move.plan("ospf-troubleshooting", "bgp/tshoot"))
    assert by_id()["ospf-troubleshooting"].path == tree / "labs/bgp/tshoot"
    with pytest.raises(LabError, match="a step moves with its series"):
        move.plan("ospf-adjacencies-hellos", "bgp")
    with pytest.raises(LabError, match="no course module"):
        move.plan("ospf-primer", "nowhere")
    with pytest.raises(LabError, match="already in"):
        move.plan("ospf-primer", "ospf")
    with pytest.raises(LabError, match="already exists"):
        move.plan("ospf-primer", "bgp/ebgp")


def test_a_series_moves_with_its_steps_and_its_frr_version(tree):
    uids = {k: l.data["uid"] for k, l in by_id().items()}
    p = move.plan("ospf-adjacencies", "bgp")
    assert [(s.name, d.parent.name) for s, d in p.moves] == [("adjacencies", "bgp"), ("adjacencies", "bgp-frr")]
    move.apply(p)
    labs = by_id()
    for i in ("ospf-adjacencies-hellos", "ospf-adjacencies-dr-bdr", "ospf-adjacencies-hellos-frr"):
        assert labs[i].data["uid"] == uids[i]
    assert "id: ospf-adjacencies-frr" in (tree / "labs/bgp-frr/adjacencies/series.yaml").read_text()
    assert core._yaml(tree / "labs/bgp-frr/module.yaml")["labs"] == ["ebgp", "adjacencies"]
    assert not core._yaml(tree / "labs/ospf-frr/module.yaml")["labs"]
    assert all(layout_errors(x) == [] for x in labs.values())


def test_an_frr_version_stays_when_the_new_module_has_none(tree):
    p = move.plan("ospf-adjacencies", "security")
    assert [d.parent.name for _, d in p.moves] == ["security"]
    assert any("ospf-adjacencies-frr stays in labs/ospf-frr" in t for t in p.todo)


def test_checkin_questions_follow_the_lab(tree):
    move.apply(move.plan("ospf-troubleshooting", "bgp"))
    src = core._yaml(tree / "labs/_checkins/ospf.yaml")
    dst = core._yaml(tree / "labs/_checkins/bgp.yaml")
    assert [q["lab"] for q in src["questions"]] == ["ospf-primer", "ospf-adjacencies-hellos", "ospf-primer"]
    assert [q["lab"] for q in dst["questions"]] == ["ospf-troubleshooting"]
    assert dst["module"] == "bgp"
    assert (tree / "labs/_checkins/ospf.yaml").read_text().startswith("# Check-in for ospf\n")
    assert checkins.validate("ospf") == []


def test_the_curriculum_row_moves_to_the_new_table(tree):
    move.apply(move.plan("ospf-troubleshooting", "bgp"))
    text = (tree / "docs/CURRICULUM.md").read_text()
    bgp = text.split("### bgp")[1].split("## Cyber")[0]
    assert "| 2 | `ospf-troubleshooting` ✓ | Troubleshooting | advanced |" in bgp
    assert "ospf-troubleshooting" not in text.split("### bgp")[0]


def test_paths_are_rewritten_but_not_in_history(tree):
    move.apply(move.plan("ospf-troubleshooting", "bgp"))
    assert (tree / "docs/GUIDE.md").read_text().startswith("See labs/bgp/troubleshooting/README.md")
    assert "labs/ospf/troubleshooting-two" in (tree / "docs/GUIDE.md").read_text()   # another folder
    assert "labs/ospf/troubleshooting" in (tree / "docs/adr/0001-old.md").read_text()
    assert "labs/ospf/troubleshooting" in (tree / "CHANGELOG.md").read_text()
    assert "ospf-troubleshooting" in (tree / "videos.yaml").read_text()   # ids stay


def test_dry_run_changes_nothing_and_prints_the_impact_table(tree, capsys):
    before = snapshot(tree)

    class A:
        what, dest, rename, before, after, dry_run = "ospf-troubleshooting", "bgp", False, None, None, True
    assert move.cmd_move(A) == 0
    out = capsys.readouterr().out
    assert snapshot(tree) == before
    assert "| Concern | Effect | Files |" in out
    for concern in ("Lab ids", "uids, progress", "Folders", "Module lists", "Check-in questions", "CURRICULUM",
                    "Series clab files", "videos.yaml", "Paths", "areas.yaml"):
        assert f"| {concern} |" in out, concern
    assert "dry run" in out


# ---------------------------------------------------------------- --rename

def test_rename_takes_the_new_id_and_keeps_every_old_one_as_an_alias(tree):
    (tree / "labs/ospf/primer/README.md").write_text("Next: `labctl start ospf-troubleshooting`; not ospf-troubleshooting-x.\n")
    uid = by_id()["ospf-troubleshooting"].data["uid"]
    move.apply(move.plan("ospf-troubleshooting", "bgp", rename=True))
    labs = by_id()
    l = labs["bgp-troubleshooting"]
    assert l.data["uid"] == uid
    assert set(l.data["aliases"]) == {"ospf-07-troubleshooting", "ospf-troubleshooting"}
    assert core.find_lab("ospf-troubleshooting").id == "bgp-troubleshooting"
    assert (tree / "labs/ospf/primer/README.md").read_text() == \
        "Next: `labctl start bgp-troubleshooting`; not ospf-troubleshooting-x.\n"
    v = (tree / "videos.yaml").read_text()
    assert "\n  bgp-troubleshooting:\n" in v
    assert "key: ospf/troubleshooting/ospf-troubleshooting.part-1" in v   # the file's own key never changes
    assert core._yaml(tree / "labs/_checkins/bgp.yaml")["questions"][0]["lab"] == "bgp-troubleshooting"
    assert "`bgp-troubleshooting`" in (tree / "docs/CURRICULUM.md").read_text()


def test_rename_of_a_series_aliases_each_step(tree):
    move.apply(move.plan("ospf-adjacencies", "security", rename=True))
    labs = by_id()
    assert {"sec-adjacencies-hellos", "sec-adjacencies-dr-bdr"} <= set(labs)
    assert labs["sec-adjacencies-hellos"].data["aliases"] == ["ospf-adjacencies-hellos"]
    assert core.find_lab("ospf-adjacencies-dr-bdr").id == "sec-adjacencies-dr-bdr"


# ---------------------------------------------------------------- moving a module

def test_a_module_moves_to_another_area(tree):
    before = snapshot(tree)
    p = move.plan("bgp", "cyber", before="security")
    assert snapshot(tree) == before
    move.apply(p)
    text = (tree / "labs/areas.yaml").read_text()
    assert "    modules: [ospf, ospf-more]   # in order\n" in text
    assert "    modules: [bgp, security]\n" in text
    assert [a["modules"] for a in core.areas()] == [["ospf", "ospf-more"], ["bgp", "security"]]
    doc = (tree / "docs/CURRICULUM.md").read_text()
    assert doc.index("## Cyber") < doc.index("### bgp")
    assert by_id()["bgp-ebgp"].data["area"] == "cyber"
    with pytest.raises(LabError, match="is not one"):
        move.plan("bgp", "nowhere")


# ---------------------------------------------------------------- git and packs

def test_move_uses_git_mv_in_a_repository(tree):
    git = ["git", "-C", str(tree), "-c", "user.name=t", "-c", "user.email=t@t"]
    subprocess.run([*git, "init", "-q"], check=True)
    subprocess.run([*git, "add", "-A"], check=True)
    subprocess.run([*git, "commit", "-qm", "x"], check=True)
    move.apply(move.plan("ospf-troubleshooting", "bgp"))
    st = subprocess.run([*git, "status", "--short"], capture_output=True, text=True, check=True).stdout
    assert "R  labs/ospf/troubleshooting/README.md -> labs/bgp/troubleshooting/README.md" in st


def test_an_exported_lab_drops_the_override(tree):
    move.apply(move.plan("ospf-troubleshooting", "bgp"))
    reload()
    data, _ = packs.export("ospf-troubleshooting")
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        y = next(tar.extractfile(m).read().decode() for m in tar.getmembers() if m.name.endswith("lab.yaml"))
    assert "\nid:" not in y


# ---------------------------------------------------------------- the text helpers

def test_list_helpers_handle_block_and_flow_lists():
    assert move.list_remove("a: [x, y, z]  # c\n", "a", "y") == "a: [x, z]  # c\n"
    assert move.list_insert("a: [x]\n", "a", "y", before="x") == "a: [y, x]\n"
    assert move.list_insert("a:\n  - x\n  # note\n  - z\nb: 1\n", "a", "y", after="x") == "a:\n  - x\n  - y\n  # note\n  - z\nb: 1\n"
    assert move.list_insert("a:\n  - x\nb: 1\n", "a", "y") == "a:\n  - x\n  - y\nb: 1\n"
    assert move.list_insert("t: 1\n", "a", "y") == "t: 1\na:\n  - y\n"
    with pytest.raises(LabError):
        move.list_remove("a:\n  - x\n", "a", "y")
    assert move.add_alias("t: 1\n", "old") == "t: 1\naliases: [old]\n"
    assert move.add_alias("aliases: [a]\n", "old") == "aliases: [a, old]\n"
    assert move.add_alias("aliases: [old]\n", "old") == "aliases: [old]\n"
