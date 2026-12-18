"""Generated lab ids and list ordering (docs/adr/0017-lab-uids-and-list-ordering.md): uids, order lists,
validation, the progress mapping, check-ins, packs and the migration. Fixture trees only, never labs/."""
import json
import subprocess
import textwrap
import time

import pytest

from pyite import checkins, core, packs, progress, uidmigrate
from pyite.uid import UID, is_uid, new_uid

LAB = """\
title: {title}
{uid}level: foundation
objectives: [one]
topology:
  nodes:
    r1: {{kind: frr}}
{extra}"""


def U():
    return new_uid()


def lab(path, title="A lab", uid=True, extra=""):
    path.mkdir(parents=True)
    u = U() if uid is True else uid
    (path / "lab.yaml").write_text(LAB.format(title=title, uid=f"uid: {u}\n" if u else "", extra=textwrap.dedent(extra)))
    (path / "README.md").write_text(f"# {title}\n")
    return u


def module(path, track, labs=None, uid=True, extra=""):
    path.mkdir(parents=True)
    text = f"title: {track.upper()} module\n" + (f"uid: {U()}\n" if uid else "") + f"track: {track}\n" + extra
    if labs is not None:
        text += "labs:\n" + "".join(f"  - {x}\n" for x in labs)
    (path / "module.yaml").write_text(text)


def series(path, steps, listed=True):
    path.mkdir(parents=True)
    text = f"title: A series\nuid: {U()}\nlevel: foundation\ntopology:\n  nodes:\n    r1: {{kind: frr}}\n"
    if listed:
        text += "steps:\n" + "".join(f"  - {s}\n" for s in steps)
    (path / "series.yaml").write_text(text)
    for s in steps:
        (path / s).mkdir()
        (path / s / "lab.yaml").write_text(f"title: step {s}\nuid: {U()}\nobjectives: [one]\n")


def reload():
    core._LABS["key"] = None
    core._COURSE["key"] = None
    return core.all_labs(include_off=True)


@pytest.fixture
def tree(tmp_path, monkeypatch):
    """A listed course: two areas, an FRR version, a series."""
    labs, packsd = tmp_path / "labs", tmp_path / "packs"
    labs.mkdir(); packsd.mkdir()
    monkeypatch.setattr(core, "LABS_DIR", labs)
    monkeypatch.setattr(core, "PACKS_DIR", packsd)
    monkeypatch.setattr(checkins, "DIR", labs / "_checkins")
    monkeypatch.delenv("PYITE_PACKS", raising=False)
    (labs / "areas.yaml").write_text("areas:\n  - id: networking\n    title: Networking\n    modules: [ospf, bgp]\n"
                                     "  - id: cyber\n    title: Cyber\n    modules: [security]\n")
    module(labs / "ospf", "ospf", ["primer", "adjacencies", "troubleshooting"], extra="aliases: [06-ospf]\n")
    lab(labs / "ospf" / "primer")
    series(labs / "ospf" / "adjacencies", ["hellos", "dr-bdr"])
    lab(labs / "ospf" / "troubleshooting")
    module(labs / "bgp", "bgp", ["ebgp"])
    orig = lab(labs / "bgp" / "ebgp")
    module(labs / "bgp-frr", "bgp", ["ebgp"], extra="id_suffix: frr\n")
    lab(labs / "bgp-frr" / "ebgp", extra=f"variant_of: {orig}\n")
    module(labs / "security", "sec", ["threats"])
    lab(labs / "security" / "threats")
    reload()
    return tmp_path


def ids(labs):
    return [l.id for l in labs]


# ---------------------------------------------------------------- uid.py

def test_uid_format_distinct_and_time_ordered():
    us = {new_uid() for _ in range(100_000)}
    assert len(us) == 100_000 and all(UID.match(u) for u in list(us)[:1000])
    a, b = new_uid(ms=1_700_000_000_000), new_uid(ms=1_700_000_000_001)
    assert a < b and is_uid(a.lower()) and not is_uid("01-not-a-uid") and not is_uid("I" * 26)


# ---------------------------------------------------------------- loader

def test_order_follows_the_lists_not_the_names(tree):
    assert ids(core.all_labs()) == ["ospf-primer", "ospf-adjacencies-hellos", "ospf-adjacencies-dr-bdr",
                                    "ospf-troubleshooting", "bgp-ebgp", "bgp-ebgp-frr", "sec-threats"]
    assert not core.LAYOUT and not any(l.data["_layout"] for l in core.all_labs())


def test_reordering_one_entry_moves_one_lab(tree):
    f = tree / "labs" / "ospf" / "module.yaml"
    f.write_text(f.read_text().replace("  - primer\n  - adjacencies\n", "  - adjacencies\n  - primer\n"))
    assert ids(reload())[:4] == ["ospf-adjacencies-hellos", "ospf-adjacencies-dr-bdr", "ospf-primer", "ospf-troubleshooting"]


def test_steps_run_in_list_order(tree):
    f = tree / "labs" / "ospf" / "adjacencies" / "series.yaml"
    f.write_text(f.read_text().replace("  - hellos\n  - dr-bdr\n", "  - dr-bdr\n  - hellos\n"))
    s = [l for l in reload() if l.series]
    assert [(l.id, l.series["step"]) for l in s] == [("ospf-adjacencies-dr-bdr", 1), ("ospf-adjacencies-hellos", 2)]
    assert s[0].series["labs"] == ["ospf-adjacencies-dr-bdr", "ospf-adjacencies-hellos"]


def test_areas_group_modules_and_frr_versions_need_no_listing(tree):
    by = {l.id: l for l in core.all_labs()}
    assert by["sec-threats"].data["area"] == "cyber" and by["bgp-ebgp"].data["area"] == "networking"
    v = by["bgp-ebgp-frr"]
    assert v.data["variant_of"] == "bgp-ebgp" and by["bgp-ebgp"].data["frr_version"] == "bgp-ebgp-frr"
    assert v.data["module"] == "bgp"


def test_both_layouts_load(tree):
    module(tree / "labs" / "03-routing", "routing", uid=False)
    lab(tree / "labs" / "03-routing" / "01-static", uid=False)
    f = tree / "labs" / "areas.yaml"
    f.write_text(f.read_text().replace("modules: [ospf, bgp]", "modules: [03-routing, ospf, bgp]"))
    labs = reload()
    assert ids(labs)[0] == "routing-static"   # a module still on folder numbers, inside a listed course
    assert core.LAYOUT.get("03-routing") and any("uid" in e for e in core.LAYOUT["03-routing"])


def test_uid_and_progress_key(tree):
    by = {l.id: l for l in core.all_labs()}
    u = by["bgp-ebgp"].data["uid"]
    assert core.find_lab(u).id == "bgp-ebgp" and core.find_lab(u.lower()).id == "bgp-ebgp"
    assert core.progress_key("bgp-ebgp") == u == core.progress_key("bgp-ebgp-frr")   # FRR shares its original's
    assert core.progress_key(by["bgp-ebgp-frr"].data["uid"]) == u
    assert core.progress_key("nothing-like-this") == "nothing-like-this"
    assert core.progress_name(u) == "bgp-ebgp"
    s = by["bgp-ebgp"].summary()
    assert s["uid"] == u and s["pkey"] == u and s["module_aliases"] == [] and s["module_pos"] == 1


def test_module_keys_and_aliases(tree):
    m = core.find_module("06-ospf")
    assert m["key"] == "ospf" and core.find_module(m["uid"])["key"] == "ospf"
    assert core.module_progress_key("06-ospf") == m["uid"] == core.module_progress_key("ospf")


# ---------------------------------------------------------------- validation (decision 4)

def problems(tree):
    reload()
    return [e for es in core.LAYOUT.values() for e in es] + [e for l in core.all_labs(include_off=True) for e in l.data["_layout"]]


def test_unlisted_folder_is_an_error(tree):
    lab(tree / "labs" / "ospf" / "extra")
    assert any("'extra' is not listed" in e for e in problems(tree))


def test_listed_missing_folder_is_an_error(tree):
    f = tree / "labs" / "ospf" / "module.yaml"
    f.write_text(f.read_text() + "  - ghost\n")
    assert any("'ghost' is listed" in e for e in problems(tree))


def test_duplicate_entry_is_an_error(tree):
    f = tree / "labs" / "ospf" / "module.yaml"
    f.write_text(f.read_text() + "  - primer\n")
    assert any("listed twice" in e for e in problems(tree))


def test_duplicate_uid_across_a_pack_and_the_course(tree):
    u = core.find_lab("ospf-primer").data["uid"]
    (tree / "packs" / "acme").mkdir()
    (tree / "packs" / "acme" / "pack.yaml").write_text("id: acme\ntitle: Acme\nmodules: [peering]\n")
    module(tree / "packs" / "acme" / "peering", "peering", ["ixp"])
    lab(tree / "packs" / "acme" / "peering" / "ixp", uid=u)
    assert any("also used by" in e for e in problems(tree))


def test_module_in_two_areas_and_unlisted_module(tree):
    f = tree / "labs" / "areas.yaml"
    f.write_text(f.read_text().replace("modules: [security]", "modules: [security, ospf]"))
    module(tree / "labs" / "orphan", "orphan", ["x"])
    lab(tree / "labs" / "orphan" / "x")
    ps = problems(tree)
    assert any("listed in networking and cyber" in e for e in ps) and any("in no area" in e for e in ps)


def test_variant_of_to_nowhere_and_leftover_number(tree):
    f = tree / "labs" / "bgp-frr" / "ebgp" / "lab.yaml"
    f.write_text(f.read_text().replace("variant_of: ", f"variant_of: {U()}\n#"))
    lab(tree / "labs" / "ospf" / "05-new")
    ps = problems(tree)
    assert any("names no lab" in e for e in ps) and any("still has its number" in e for e in ps)


def test_bad_or_missing_uid(tree):
    f = tree / "labs" / "ospf" / "primer" / "lab.yaml"
    f.write_text(f.read_text().replace("uid: ", "#uid: "))
    assert any("no 'uid:'" in e for e in problems(tree))
    f.write_text(f.read_text().replace("#uid: ", "uid: x"))
    assert any("not a ULID" in e for e in problems(tree))


# ---------------------------------------------------------------- progress mapping

@pytest.fixture
def prof(tree, monkeypatch):
    monkeypatch.setattr(progress, "FILE", tree / "profiles.json")
    monkeypatch.setattr(progress, "BACKUP", tree / "profiles.json.pre-0017")
    progress._MAPPED["key"] = None
    return tree / "profiles.json"


def write_profiles(f, labs, modules=None, recent=None, open_=None):
    f.write_text(json.dumps({"profiles": {"aaaaaaaaaaaa": {"name": "Fluffhead", "labs": labs, "modules": modules or {},
                                                           "recent": recent or [], "open": open_ or {}}}}))


def test_progress_names_map_to_uids_and_merge(prof):
    u = core.find_lab("bgp-ebgp").data["uid"]
    mu = core.find_module("ospf")["uid"]
    write_profiles(prof, {"bgp-ebgp": {"tasks": [1], "run_s": 10, "opened": 5},
                          "bgp-ebgp-frr": {"tasks": [2], "run_s": 5, "opened": 9, "done": "checks"},
                          "ospf-primer": {"done": "manual"}, "pack.later-lab": {"tasks": [1]}},
                   modules={"06-ospf": {"skipped": True}},
                   recent=[{"t": 1, "kind": "done", "lab": "bgp-ebgp-frr"}, {"t": 2, "kind": "checkin", "module": "06-ospf"}],
                   open_={"bgp-ebgp": {"lab": "bgp-ebgp", "topo": "x", "since": 1, "seen": 1}})
    d = progress._load()
    p = d["profiles"]["aaaaaaaaaaaa"]
    assert d["format"] == 2 and p["labs"][u] == {"tasks": [1, 2], "run_s": 15, "opened": 9, "done": "checks"}
    assert p["labs"][core.find_lab("ospf-primer").data["uid"]] == {"done": "manual"}
    assert p["labs"]["pack.later-lab"] == {"tasks": [1]}   # unknown: kept as it is
    assert p["modules"] == {mu: {"skipped": True}} and p["recent"][0]["lab"] == u and p["recent"][1]["module"] == mu
    assert list(p["open"]) == [u]
    assert (prof.parent / "profiles.json.pre-0017").is_file()
    first = prof.read_text()
    progress._MAPPED["key"] = None
    progress._load()
    assert prof.read_text() == first   # a second run changes nothing
    # the page still sees readable keys
    g = progress.get("aaaaaaaaaaaa")
    assert g["labs"]["bgp-ebgp"]["tasks"] == [1, 2] and g["modules"]["ospf"]["skipped"]


def test_unknown_key_maps_once_its_pack_appears(prof):
    write_profiles(prof, {"acme.peering-ixp": {"tasks": [1]}})
    progress._load()
    (prof.parent / "packs" / "acme").mkdir()
    (prof.parent / "packs" / "acme" / "pack.yaml").write_text("id: acme\ntitle: Acme\nmodules: [peering]\n")
    module(prof.parent / "packs" / "acme" / "peering", "peering", ["ixp"])
    u = lab(prof.parent / "packs" / "acme" / "peering" / "ixp")
    reload()
    progress._MAPPED["key"] = None
    assert list(progress._load()["profiles"]["aaaaaaaaaaaa"]["labs"]) == [u]


def test_checkin_under_old_key_still_skips(prof, tree):
    (tree / "labs" / "_checkins").mkdir()
    write_profiles(prof, {}, modules={"06-ospf": {"skipped": True}})
    progress._load()
    mu = core.find_module("ospf")["uid"]
    labs = [l.summary() | {"tasks": 1} for l in core.all_labs()]
    dash = progress.dashboard("aaaaaaaaaaaa", labs, mode="mixed")
    assert dash["modules"]["ospf"]["skipped"] > 0
    assert progress.clear_checkin("aaaaaaaaaaaa", "06-ospf") == {}
    assert "skipped" not in json.loads(prof.read_text())["profiles"]["aaaaaaaaaaaa"]["modules"][mu]


def test_checkin_file_found_by_alias(tree):
    (tree / "labs" / "_checkins").mkdir()
    (tree / "labs" / "_checkins" / "ospf.yaml").write_text("module: ospf\nask: 1\npass: 1\nquestions:\n"
                                                         "  - {q: a, options: [b, c], lab: ospf-primer, why: d}\n")
    assert checkins.start("06-ospf")["module"] == "ospf"
    assert checkins.module_key("06-ospf") == "ospf"


# ---------------------------------------------------------------- find_lab and new labs

def test_find_lab_order(tree):
    l = core.find_lab("ospf-primer")
    assert core.find_lab(l.data["uid"]) is not None and core.find_lab("ospf-pri").id == "ospf-primer"


def test_new_lab_in_a_listed_module_gets_its_line_and_uid(tree):
    p = core.new_lab_dir("ospf/new-thing")
    assert p.name == "new-thing"
    lab(p, uid=False)
    core.register_new_lab(p)
    assert "  - new-thing\n" in (tree / "labs" / "ospf" / "module.yaml").read_text()
    assert is_uid(core._yaml(p / "lab.yaml")["uid"])
    assert ids(reload())[4] == "ospf-new-thing" and not core.LAYOUT   # appended at the end


def test_new_lab_by_old_module_key(tree):
    assert core.new_lab_dir("06-ospf/x").parent.name == "ospf"


# ---------------------------------------------------------------- packs

STP = "ospf-primer"


def layout_problems(review):   # the fixture labs have no full workbook: only layout problems count here
    return [e for es in review["problems"].values() for e in es if "README" not in e]


def test_export_keeps_uids_and_reimport_is_an_update(tree):
    u = core.find_lab(STP).data["uid"]
    data, name = packs.export(STP, as_id="prim")
    r = packs.stage(data)
    assert r["labs"][0]["id"] == "prim.ospf-primer" and not layout_problems(r), r["problems"]
    assert r["copies"]   # the course has the same lab: importing it is a copy
    done = packs.commit(r["token"])
    assert done["reissued"] and u in done["reissued"]
    newu = done["reissued"][u]
    y = core._yaml(tree / "packs" / "prim" / "ospf" / "primer" / "lab.yaml")
    assert y["uid"] == newu and y["copied_from"] == u
    # export the installed pack and import it again over itself: an update keeps its uids
    data, _ = packs.export("prim")
    r = packs.stage(data)
    done = packs.commit(r["token"], replace=True)
    assert not done["reissued"]
    assert core._yaml(tree / "packs" / "prim" / "ospf" / "primer" / "lab.yaml")["uid"] == newu


def test_format_1_pack_is_upgraded(tree, tmp_path):
    import io, tarfile
    src = tmp_path / "old" / "oldp"
    (src / "01-labs" / "01-pair").mkdir(parents=True)
    (src / "pack.yaml").write_text("id: oldp\ntitle: Old\npyite_format: 1\n")
    (src / "01-labs" / "module.yaml").write_text("title: Labs\ntrack: x\n")
    (src / "01-labs" / "01-pair" / "lab.yaml").write_text(LAB.format(title="Pair", uid="", extra=""))
    (src / "01-labs" / "01-pair" / "README.md").write_text("# Pair\n\n## Verify\n\n```console\nlabctl check oldp.x-pair\n```\n")
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        tar.add(src, arcname="oldp")
    r = packs.stage(buf.getvalue())
    assert r["upgraded"] and r["labs"][0]["id"] == "oldp.x-pair" and not layout_problems(r), r["problems"]
    staged = packs._staged(r["token"])
    assert (staged / "labs" / "pair" / "lab.yaml").is_file() and is_uid(core._yaml(staged / "labs" / "pair" / "lab.yaml")["uid"])
    assert core._yaml(staged / "pack.yaml")["modules"] == ["labs"]


def test_in_pack_duplicate_is_refused(tree, tmp_path):
    import io, tarfile
    src = tmp_path / "dup" / "dupp"
    u = U()
    (src).mkdir(parents=True)
    (src / "pack.yaml").write_text("id: dupp\ntitle: Dup\nmodules: [m]\npyite_format: 2\n")
    module(src / "m", "m", ["a", "b"])
    lab(src / "m" / "a", uid=u)
    lab(src / "m" / "b", uid=u)
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        tar.add(src, arcname="dupp")
    with pytest.raises(core.LabError, match="twice"):
        packs.stage(buf.getvalue())


# ---------------------------------------------------------------- migration (scripts/dev/migrate-uids.py's code)

@pytest.fixture
def numbered(tmp_path, monkeypatch):
    """A course before ADR-0017, as a git repository: NN- folders, area: in module.yaml."""
    repo = tmp_path / "repo"
    labs = repo / "labs"
    labs.mkdir(parents=True)
    monkeypatch.setattr(core, "REPO", repo)
    monkeypatch.setattr(core, "LABS_DIR", labs)
    monkeypatch.setattr(core, "PACKS_DIR", repo / "packs")
    monkeypatch.setattr(uidmigrate, "ID_MAP", repo / "docs" / "adr" / "0017-id-map.tsv")
    monkeypatch.delenv("PYITE_PACKS", raising=False)
    (repo / "docs" / "adr").mkdir(parents=True)
    (labs / "areas.yaml").write_text("areas:\n  - id: networking   # the course\n    title: Networking\n"
                                     "  - id: cyber\n    title: Cyber\n")
    module(labs / "06-ospf", "ospf", uid=False, extra="# a comment that must stay\n")
    lab(labs / "06-ospf" / "00-primer", uid=False)
    series(labs / "06-ospf" / "01-adjacencies", ["01-hellos", "02-dr-bdr"], listed=False)
    for f in (labs / "06-ospf" / "01-adjacencies").rglob("*.yaml"):
        f.write_text("\n".join(x for x in f.read_text().splitlines() if not x.startswith("uid:")) + "\n")
    lab(labs / "06-ospf" / "05-troubleshooting", uid=False)
    module(labs / "06-ospf-frr", "ospf", uid=False, extra="id_suffix: frr\n")
    lab(labs / "06-ospf-frr" / "01-troubleshooting", uid=False)
    module(labs / "22-security", "sec", uid=False, extra="area: cyber\nafter: 06-ospf\n")
    lab(labs / "22-security" / "01-threats", uid=False)
    (labs / "_checkins").mkdir()
    (labs / "_checkins" / "06-ospf.yaml").write_text("module: 06-ospf\nask: 1\npass: 1\nquestions: []\n")
    (labs / "06-ospf" / "00-primer" / "README.md").write_text("See `06-ospf` and labs/06-ospf/01-adjacencies/configs.\n")
    (repo / "docs" / "CURRICULUM.md").write_text("### 06-ospf — OSPF\n")
    (repo / "t.py").write_text('A = LABS / "06-ospf" / "00-primer"\nB = root / "labs" / "06-ospf" / "01-adjacencies"\n'
                               'C = "06-ospf/05-troubleshooting"\nD = "06-ospf" / "99-none"\n')
    for c in (["init", "-q"], ["add", "-A"], ["-c", "user.email=t@t", "-c", "user.name=t", "commit", "-qm", "x"]):
        subprocess.run(["git", *c], cwd=repo, check=True)
    reload()
    return repo


def snap():
    return [(l.id, l.data.get("variant_of"), (l.series or {}).get("step")) for l in reload()]


def test_migration_dry_run_writes_nothing_and_apply_keeps_ids_and_order(numbered):
    before = snap()
    p = uidmigrate.plan(core.LABS_DIR, course=True)
    assert len(p.renames) == 10 and not subprocess.run(["git", "status", "--porcelain"], cwd=numbered,
                                                        capture_output=True, text=True).stdout
    uidmigrate.apply_renames(p, git=True)
    uidmigrate.apply_edits(p)
    after = snap()
    # the same labs in each module, in order; the module order now follows the areas
    assert sorted(before) == sorted(after) and [x for x in after if x[0].startswith("ospf")] == [x for x in before if x[0].startswith("ospf")]
    labs = numbered / "labs"
    assert not core.LAYOUT and not any(l.data["_layout"] for l in core.all_labs(include_off=True)), core.LAYOUT
    mod = (labs / "ospf" / "module.yaml").read_text()
    assert "# a comment that must stay" in mod and "aliases: [06-ospf]" in mod and "  - primer\n" in mod
    assert "modules: [ospf]" in (labs / "areas.yaml").read_text() and "modules: [security]" in (labs / "areas.yaml").read_text()
    assert "# the course" in (labs / "areas.yaml").read_text()
    sec = (labs / "security" / "module.yaml").read_text()
    assert "area:" not in sec and "after: ospf" in sec
    v = core._yaml(labs / "ospf-frr" / "troubleshooting" / "lab.yaml")
    assert v["variant_of"] == core._yaml(labs / "ospf" / "troubleshooting" / "lab.yaml")["uid"]
    assert (labs / "_checkins" / "ospf.yaml").read_text().startswith("module: ospf\n")
    readme = (labs / "ospf" / "primer" / "README.md").read_text()
    assert "`ospf`" in readme and "labs/ospf/adjacencies/configs" in readme
    assert (numbered / "docs" / "CURRICULUM.md").read_text() == "### ospf — OSPF\n"
    assert (numbered / "t.py").read_text() == ('A = LABS / "ospf" / "primer"\nB = root / "labs" / "ospf" / "adjacencies"\n'
                                               'C = "ospf/troubleshooting"\nD = "ospf" / "99-none"\n')
    # a second run is a no-op
    p2 = uidmigrate.plan(core.LABS_DIR, course=True)
    assert not p2.renames
    status = subprocess.run(["git", "status", "--porcelain"], cwd=numbered, capture_output=True, text=True).stdout
    uidmigrate.apply_edits(p2)
    assert subprocess.run(["git", "status", "--porcelain"], cwd=numbered, capture_output=True, text=True).stdout == status


def test_migration_after_a_rebase_places_a_new_numbered_lab(numbered):
    p = uidmigrate.plan(core.LABS_DIR, course=True)
    uidmigrate.apply_renames(p, git=True)
    uidmigrate.apply_edits(p)
    uidmigrate.ID_MAP.write_text("\n".join(uidmigrate.id_map_rows(p)) + "\n")
    # a branch added 03-new, between 01-adjacencies and 05-troubleshooting
    lab(numbered / "labs" / "ospf" / "03-new", uid=False)
    assert any("still has its number" in e for e in [e for l in reload() for e in l.data["_layout"]])
    p = uidmigrate.plan(core.LABS_DIR, course=True)
    uidmigrate.apply_renames(p, git=False)
    uidmigrate.apply_edits(p)
    assert [l.id for l in reload() if l.id.startswith("ospf-") and not l.id.endswith("-frr")] == \
        ["ospf-primer", "ospf-adjacencies-hellos", "ospf-adjacencies-dr-bdr", "ospf-new", "ospf-troubleshooting"]
    assert not core.LAYOUT and not any(l.data["_layout"] for l in core.all_labs(include_off=True))


# ---------------------------------------------------------------- lab_sequence (user, 2026-12-17)

def test_lab_sequence_defaults_to_strict_and_can_be_suggested(tree):
    assert core.find_lab("ospf-primer").summary()["lab_sequence"] is True
    f = tree / "labs" / "bgp" / "module.yaml"
    f.write_text(f.read_text() + "lab_sequence: no\n")
    reload()
    assert core.find_lab("bgp-ebgp").summary()["lab_sequence"] is False
    assert core.find_lab("bgp-ebgp-frr").summary()["lab_sequence"] is False   # an FRR version follows its original
    f.write_text(f.read_text().replace("lab_sequence: no", "lab_sequence: maybe"))
    assert any("lab_sequence must be yes or no" in e for e in problems(tree))


def test_unlisted_module_keeps_its_area_until_listed(tree):   # #1009
    m = tree / "labs" / "37-new"
    m.mkdir()
    (m / "module.yaml").write_text("title: New\ntrack: nw\narea: cyber\n")
    reload()
    assert core.course_modules()["37-new"] == {"pos": 10_000, "area": "cyber", "listed": False}


# ---------------------------------------------------------------- labctl new: series and empty lists (#1012)

def test_new_lab_in_a_module_whose_labs_list_is_still_empty(tree):
    m = tree / "labs" / "fresh"
    m.mkdir()
    (m / "module.yaml").write_text("title: Fresh\nuid: 01MA3N5Z0RAMB4CT652VBVYPAC\ntrack: fr\n"
                                   "labs:   # course order (ADR-0017)\n")
    f = tree / "labs" / "areas.yaml"
    f.write_text(f.read_text().replace("modules: [ospf, bgp]", "modules: [ospf, bgp, fresh]"))
    p = core.new_lab_dir("fresh/first")
    assert p.name == "first"                       # not 01-first
    lab(p, uid=False)
    core.register_new_lab(p)
    assert "labs:   # course order (ADR-0017)\n  - first\n" in (m / "module.yaml").read_text()
    reload()
    assert core.find_lab("fr-first") and not core.LAYOUT


def test_new_series_and_a_second_step(tree):
    from pyite.scaffold import new_lab
    first = new_lab("ospf/areas/basics", "Area basics", "frr", 3, series=True)
    sdir = tree / "labs" / "ospf" / "areas"
    assert first == sdir / "basics" and (sdir / "series.yaml").is_file() and (sdir / "configs" / "r3.conf").is_file()
    assert "  - areas\n" in (tree / "labs" / "ospf" / "module.yaml").read_text()
    assert "steps:   # order of the steps (ADR-0017)\n  - basics\n" in (sdir / "series.yaml").read_text()
    second = new_lab("ospf/areas/stub", "Stub areas", "frr", 2)
    assert second == sdir / "stub" and "  - basics\n  - stub\n" in (sdir / "series.yaml").read_text()
    reload()
    a, b = core.find_lab("ospf-areas-basics"), core.find_lab("ospf-areas-stub")
    assert a.series["step"] == 1 and b.series["step"] == 2 and set(a.nodes) == {"r1", "r2", "r3"}
    assert is_uid(a.series["uid"]) and is_uid(b.data["uid"]) and not core.LAYOUT
    assert not [e for e in core.validate(b) if not e.startswith("README")]


def test_new_step_needs_the_series(tree):
    with pytest.raises(core.LabError, match="no series nope"):
        core.new_lab_dir("ospf/nope/x")
