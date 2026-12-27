"""Course tree and pack layout (ADR-0013): ids, order, aliases, packs."""
import textwrap

import pytest

from pyite import core

LAB = """\
title: {title}
level: foundation
objectives: [one]
topology:
  nodes:
    r1: {{kind: frr}}
{extra}"""


def lab(path, title="A lab", extra=""):
    path.mkdir(parents=True)
    (path / "lab.yaml").write_text(LAB.format(title=title, extra=textwrap.dedent(extra)))


def module(path, track, title="Module"):
    path.mkdir(parents=True)
    (path / "module.yaml").write_text(f"title: {title}\ntrack: {track}\n")


def series(path, steps):
    path.mkdir(parents=True)
    (path / "series.yaml").write_text("title: A series\nlevel: foundation\ntopology:\n  nodes:\n    r1: {kind: frr}\n")
    for s in steps:
        (path / s).mkdir()
        (path / s / "lab.yaml").write_text(f"title: step {s}\nobjectives: [one]\n")


@pytest.fixture
def tree(tmp_path, monkeypatch):
    labs, packs = tmp_path / "labs", tmp_path / "packs"
    labs.mkdir(); packs.mkdir()
    monkeypatch.setattr(core, "LABS_DIR", labs)
    monkeypatch.setattr(core, "PACKS_DIR", packs)
    monkeypatch.delenv("PYITE_PACKS", raising=False)
    module(labs / "06-ospf", "ospf")
    series(labs / "06-ospf" / "01-adjacencies", ["01-hellos", "02-dr-bdr"])
    lab(labs / "06-ospf" / "07-troubleshooting")
    module(labs / "09-internet-edge", "inet")
    lab(labs / "09-internet-edge" / "06-multihoming-te", extra="aliases: [inet-06-multihoming-te]\n")
    lab(labs / "legacy-flat", extra="id: legacy-flat\nmodule: 03-routing\norder: 1\n")
    return tmp_path


def ids(labs):
    return [l.id for l in labs]


def test_ids_come_from_the_path_without_numbers(tree):
    assert ids(core.all_labs()) == ["legacy-flat", "ospf-adjacencies-hellos", "ospf-adjacencies-dr-bdr",
                                    "ospf-troubleshooting", "inet-multihoming-te"]


def test_order_is_the_folder_numbers(tree):
    by = {l.id: l for l in core.all_labs()}
    assert by["ospf-adjacencies-hellos"].data["order"] == pytest.approx(1.01)
    assert by["ospf-adjacencies-dr-bdr"].data["order"] == pytest.approx(1.02)
    assert by["ospf-troubleshooting"].data["order"] == 7.0
    assert by["inet-multihoming-te"].data["module"] == "09-internet-edge"


def test_renumbering_a_folder_keeps_the_id(tree):
    (tree / "labs/06-ospf/07-troubleshooting").rename(tree / "labs/06-ospf/00-troubleshooting")
    got = ids(core.all_labs())
    assert got.index("ospf-troubleshooting") < got.index("ospf-adjacencies-hellos")


def test_series_and_container_names(tree):
    l = core.find_lab("ospf-adjacencies-dr-bdr")
    assert l.series["id"] == "ospf-adjacencies" and l.series["step"] == 2
    assert l.container("r1") == "nf-ospf-adjacencies-r1"
    assert l.cfg_dir == tree / "labs/06-ospf/01-adjacencies/configs"


def test_alias_finds_the_lab_exactly_and_by_prefix(tree):
    assert core.find_lab("inet-06-multihoming-te").id == "inet-multihoming-te"
    assert core.find_lab("inet-06").id == "inet-multihoming-te"


def test_tree_labs_validate_clean(tree):
    for l in core.all_labs():
        assert not [e for e in core.validate(l) if "folder" in e or "id" in e or "module" in e], l.id


def test_declared_id_module_order_are_layout_errors(tree):
    lab(tree / "labs/06-ospf/08-extra", extra="id: ospf-08-extra\nmodule: 06-ospf\norder: 8\n")
    errs = core.validate(core.find_lab("ospf-extra"))
    assert any("doesn't match its folder" in e for e in errs)
    assert any("'module:' comes from the folder layout" in e for e in errs)
    assert any("'order:' comes from the folder layout" in e for e in errs)


def test_unnumbered_folder_in_a_module_is_an_error(tree):
    lab(tree / "labs/06-ospf/scratch")
    errs = core.validate(core.find_lab("ospf-scratch"))
    assert any("must be NN-<slug>" in e for e in errs)


def test_duplicate_ids_are_reported(tree):
    lab(tree / "labs/06-ospf/09-troubleshooting")    # same slug, so same id as 07-troubleshooting
    labs = core.all_labs()
    assert "ospf-troubleshooting" in core.DUPLICATES
    errs = core.validate(next(l for l in labs if l.path.name == "09-troubleshooting"))
    assert any("claimed by more than one lab" in e for e in errs)


def test_pack_ids_are_prefixed_and_list_after_the_course(tree):
    p = tree / "packs/acme"
    p.mkdir()
    (p / "pack.yaml").write_text("id: acme\ntitle: Acme\n")
    module(p / "01-peering", "peering")
    lab(p / "01-peering" / "01-ixp-basics")
    labs = core.all_labs()
    assert ids(labs)[-1] == "acme.peering-ixp-basics"
    assert labs[-1].data["module"] == "acme.01-peering"
    assert labs[-1].container("r1") == "nf-acme.peering-ixp-basics-r1"


def test_pack_after_places_it_behind_that_module(tree):
    p = tree / "packs/acme"
    p.mkdir()
    (p / "pack.yaml").write_text("id: acme\nafter: 06-ospf\n")
    module(p / "01-peering", "peering")
    lab(p / "01-peering" / "01-ixp-basics")
    got = ids(core.all_labs())
    assert got.index("ospf-troubleshooting") < got.index("acme.peering-ixp-basics") < got.index("inet-multihoming-te")


def test_extra_pack_folders_from_env(tree, monkeypatch):
    extra = tree / "elsewhere"
    (extra / "mine").mkdir(parents=True)
    (extra / "mine" / "pack.yaml").write_text("title: Mine\n")
    module(extra / "mine" / "01-stuff", "stuff")
    lab(extra / "mine" / "01-stuff" / "01-first")
    monkeypatch.setenv("PYITE_PACKS", str(extra))
    assert "mine.stuff-first" in ids(core.all_labs())


def test_new_lab_dir_for_your_own_lab_goes_in_the_my_pack(tree):
    p = core.new_lab_dir("triangle")
    assert p == tree / "packs/my/01-labs/01-triangle"
    p.mkdir(); (p / "lab.yaml").write_text(LAB.format(title="T", extra=""))
    assert core.new_lab_dir("square").name == "02-square"
    assert core.load_lab(p).id == "my.triangle"


def test_new_lab_dir_for_a_course_lab(tree):
    assert core.new_lab_dir("06-ospf/08-virtual-links") == tree / "labs/06-ospf/08-virtual-links"
    assert core.new_lab_dir("06-ospf/virtual-links").name == "08-virtual-links"   # next free number
    with pytest.raises(core.LabError, match="already exists"):
        core.new_lab_dir("06-ospf/09-troubleshooting")                           # slug taken
    with pytest.raises(core.LabError, match="is taken"):
        core.new_lab_dir("06-ospf/07-other")                                     # position taken
    with pytest.raises(core.LabError, match="no module"):
        core.new_lab_dir("04-ip-services/01-nat")


def test_scaffold_writes_a_lab_that_validates(tree):
    from pyite.scaffold import new_lab
    path = new_lab("06-ospf/virtual-links", "Virtual links", "frr", 2)
    l = core.load_lab(path)
    assert l.id == "ospf-virtual-links"
    assert not [e for e in core.validate(l) if not e.startswith("README")]


def test_builder_saves_into_the_my_pack_and_round_trips(tree):
    from pyite import builder
    data = {"id": "triangle", "title": "Triangle",
            "topology": {"nodes": {"r1": {"kind": "frr"}, "r2": {"kind": "frr"}}, "links": ["r1:eth1 -- r2:eth1"]}}
    r = builder.save(data, "addressed")
    assert r["id"] == "my.triangle" and r["path"].endswith("packs/my/01-labs/01-triangle/")
    src = builder.source(core.find_lab("my.triangle"))
    assert src["data"]["id"] == "my.triangle" and src["editable"]
    assert not any(ln.startswith("id:") for ln in (tree / "packs/my/01-labs/01-triangle/lab.yaml").read_text().splitlines())
    r2 = builder.save(src["data"], "addressed")          # saving again edits the same folder
    assert r2["id"] == "my.triangle" and not (tree / "packs/my/01-labs/02-triangle").exists()


READING = """\
# What a network is

Some words.

```mermaid
flowchart LR
  a --> b
```

## Check your understanding

1. Why?

## Where you'll see this

- `basics-packets`
"""


def reading(path, readme=READING, extra=""):
    path.mkdir(parents=True)
    (path / "lab.yaml").write_text(f"type: reading\ntitle: What a network is\nlevel: foundation\nduration: 10\n"
                                   f"objectives: [one]\n{extra}")
    (path / "README.md").write_text(readme)


def test_reading_lesson_validates_without_a_topology(tree):
    module(tree / "labs/00-start-here", "start")
    reading(tree / "labs/00-start-here/01-what-a-network-is")
    l = core.find_lab("start-what-a-network-is")
    assert l.reading and l.summary()["type"] == "reading"
    assert core.validate(l) == []


def test_reading_lesson_rules(tree):
    module(tree / "labs/00-start-here", "start")
    reading(tree / "labs/00-start-here/01-lesson", readme="# T\n\nNo diagram, no sections.\n",
            extra="topology:\n  nodes:\n    r1: {kind: frr}\n")
    errs = core.validate(core.find_lab("start-lesson"))
    assert any("no topology" in e for e in errs)
    assert any("mermaid" in e for e in errs)
    assert any("Check your understanding" in e for e in errs)
    assert any("Where you'll see this" in e for e in errs)


def test_reading_lesson_cannot_be_deployed(tree):
    module(tree / "labs/00-start-here", "start")
    reading(tree / "labs/00-start-here/01-what-a-network-is")
    with pytest.raises(core.LabError, match="reading lesson"):
        core.deploy(core.find_lab("start-what-a-network-is"))


def test_labs_are_type_lab_and_other_types_are_rejected(tree):
    assert core.find_lab("ospf-troubleshooting").summary()["type"] == "lab"
    lab(tree / "labs/06-ospf/08-odd", extra="type: quiz\n")
    assert any("type must be" in e for e in core.validate(core.find_lab("ospf-odd")))


def test_lab_yaml_read_retries_while_the_mount_catches_up(tree, monkeypatch):
    """Right after the Mac rewrites a file the VM can see it missing for a moment (/pyite mount race)."""
    monkeypatch.setattr(core.time, "sleep", lambda s: None)
    f = tree / "labs/06-ospf/07-troubleshooting/lab.yaml"
    real, calls = type(f).read_text, []

    def flaky(self, *a, **k):
        if self == f and len(calls) < 2:
            calls.append(1)
            raise FileNotFoundError(self)
        return real(self, *a, **k)
    monkeypatch.setattr(type(f), "read_text", flaky)
    assert core.load_lab(f.parent).id == "ospf-troubleshooting" and len(calls) == 2


def test_lab_yaml_that_is_not_a_mapping_is_a_clear_error(tree, monkeypatch):
    monkeypatch.setattr(core.time, "sleep", lambda s: None)
    (tree / "labs/06-ospf/07-troubleshooting/lab.yaml").write_text("just a string\n")
    with pytest.raises(core.LabError, match="expected a mapping"):
        core.load_lab(tree / "labs/06-ospf/07-troubleshooting")


def test_sh_solution_files_run_in_the_node_shell_first(tree, monkeypatch):
    """solution/taskN/<node>.sh runs as a shell script (tunnels, sysctls), before that node's config file."""
    lab_dir = tree / "labs/06-ospf/07-troubleshooting"
    (lab_dir / "README.md").write_text("# T\n\n**Task 1.** Do it.\n")
    t1 = lab_dir / "solution/task1"
    t1.mkdir(parents=True)
    (t1 / "r1.conf").write_text("router ospf\n")
    (t1 / "r1.sh").write_text("ip link add gre1 type gre\n")
    calls = []
    monkeypatch.setattr(core, "sh", lambda argv, **k: calls.append((argv, k.get("input"))) or
                        __import__("subprocess").CompletedProcess(argv, 0, "", ""))
    lab = core.find_lab("ospf-troubleshooting")
    monkeypatch.setitem(lab.nodes["r1"], "kind", "frr")
    res = core.solve(lab)
    assert [n for n, _ in res] == ["task1/r1.sh", "task1/r1.conf"]
    assert calls[0][0][-3:] == core.staged(["sh", "-s"]) and calls[0][1].startswith("ip link add")   # FRR image: sh, not bash
    assert "vtysh" in " ".join(calls[1][0])
    assert not [e for e in core.validate(lab) if "solution" in e]


def test_glossary_lint_hyphenated_and_compound_terms(tmp_path):
    """IS-IS is one term; HMAC-MD5 is a compound of known terms; a term must be spelled out at first use."""
    from types import SimpleNamespace
    (tmp_path / "README.md").write_text(
        "# Title with ZZZ\n\nRun IS-IS with HMAC-MD5 keys and BFD.\n\n"
        "Bidirectional Forwarding Detection (BFD) is spelled out.\n\n## Reference\n\nQQQ\n")
    g = {"BFD": {"expansion": "Bidirectional Forwarding Detection"}, "HMAC": {"expansion": "x"},
         "MD5": {"expansion": "y"}, "IS-IS": {"expansion": "Intermediate System to Intermediate System"}}
    lab = SimpleNamespace(path=tmp_path)
    warns = core.glossary_lint(lab, g) + core.glossary_first_use(lab, g)
    # BFD is spelled out only in the next paragraph, after its first use; HMAC-MD5 is a known compound
    assert warns == ["acronyms not spelled out at first use (ICD §1.2): BFD, IS-IS"]
    del g["IS-IS"]
    assert core.glossary_lint(SimpleNamespace(path=tmp_path), g)[0] == "acronyms not in the glossary (add them, ICD §6.4): IS-IS"


def test_mermaid_lint():
    ok = "```mermaid\nflowchart LR\n  a[\"one<br/>two\"] --> b\n```\n"
    assert core.mermaid_lint(ok) == []
    assert "literal" in core.mermaid_lint('```mermaid\nflowchart LR\n  a["one\\ntwo"] --> b\n```\n')[0]
    seq = "```mermaid\nsequenceDiagram\n  participant link as the link\n  a->>b: x; y\n```\n"
    errs = core.mermaid_lint(seq)
    assert any("keyword" in e for e in errs) and any("';'" in e for e in errs)


def test_id_suffix_gives_the_frr_version_the_original_ids_plus_frr(tree):
    labs = tree / "labs"
    module(labs / "06-ospf-frr", "ospf", title="OSPF in depth (FRR)")
    with open(labs / "06-ospf-frr" / "module.yaml", "a") as f:
        f.write("id_suffix: frr\n")
    series(labs / "06-ospf-frr" / "01-adjacencies", ["01-hellos", "02-dr-bdr"])
    lab(labs / "06-ospf-frr" / "07-troubleshooting")
    got = ids(core.all_labs())
    assert got == ["legacy-flat", "ospf-adjacencies-hellos", "ospf-adjacencies-dr-bdr", "ospf-troubleshooting",
                   "ospf-adjacencies-hellos-frr", "ospf-adjacencies-dr-bdr-frr", "ospf-troubleshooting-frr",
                   "inet-multihoming-te"]
    l = core.find_lab("ospf-adjacencies-dr-bdr-frr")
    assert l.series["id"] == "ospf-adjacencies-frr"
    # listed in its original's module; the lab-versions mode picks which version shows
    assert l.data["module"] == "06-ospf" and l.data["variant_of"] == "ospf-adjacencies-dr-bdr"
    assert core.find_lab("ospf-adjacencies-dr-bdr").data["frr_version"] == "ospf-adjacencies-dr-bdr-frr"
    assert core.progress_id("ospf-troubleshooting-frr") == "ospf-troubleshooting"
    assert core.progress_id("ospf-troubleshooting") == "ospf-troubleshooting"
    assert not core.DUPLICATES


def test_an_frr_version_shares_its_originals_progress_and_the_mode_is_per_profile(tree, tmp_path, monkeypatch):
    from pyite import progress
    monkeypatch.setattr(progress, "FILE", tmp_path / "profiles.json")
    labs = tree / "labs"
    module(labs / "06-ospf-frr", "ospf")
    with open(labs / "06-ospf-frr" / "module.yaml", "a") as f:
        f.write("id_suffix: frr\n")
    lab(labs / "06-ospf-frr" / "07-troubleshooting")
    pid = progress.create("Fluffhead")["id"]
    progress.mark(pid, "ospf-troubleshooting-frr", True)
    p = progress.get(pid)
    assert p["labs"]["ospf-troubleshooting"]["done"] and "ospf-troubleshooting-frr" not in p["labs"]
    assert p["lab_mode"] == "mixed" and progress.set_mode(pid, "frr")["lab_mode"] == "frr"
    with pytest.raises(core.LabError):
        progress.set_mode(pid, "srl")


def test_a_lab_file_that_does_not_parse_is_reported_not_dropped(tree):   # Gitea #17
    bad = tree / "labs/06-ospf/08-broken"
    bad.mkdir()
    (bad / "lab.yaml").write_text("title: Broken\nchecks:\n  - cmd: tc qdisc show dev eth2 parent 10: x\n")
    assert "ospf-broken" not in ids(core.all_labs())
    assert list(core.BROKEN) == ["06-ospf/08-broken"]
    assert core.BROKEN["06-ospf/08-broken"].startswith("lab.yaml line 3, column ")
    with pytest.raises(core.LabError, match=r"ospf-broken.*labs/06-ospf/08-broken: lab.yaml line 3"):
        core.find_lab("ospf-broken")
    with pytest.raises(core.LabError, match=r"try: labctl list"):
        core.find_lab("ospf-nothing-like-it")


def test_a_vrf_lab_stops_before_deploy_when_the_module_is_missing(tree, monkeypatch):   # Gitea #13
    d = tree / "labs/06-ospf/07-troubleshooting"
    (d / "configs").mkdir()
    (d / "configs/r1.conf").write_text("vrf red\nexit-vrf\nrouter bgp 65000 vrf red\n")
    l = core.find_lab("ospf-troubleshooting")
    assert core.kernel_needs(l) == ["vrf"]
    monkeypatch.setattr(core, "_module_ok", lambda m: False)
    with pytest.raises(core.LabError, match=r"needs the kernel modules vrf.*linux-modules-extra-"):
        core.kernel_preflight(l)
    monkeypatch.setattr(core, "_module_ok", lambda m: True)
    core.kernel_preflight(l)
    assert core.kernel_needs(core.find_lab("inet-multihoming-te")) == []


def test_a_soft_roce_lab_needs_rdma_rxe(tree):   # ai-networking captures real RoCEv2 frames over a veth
    d = tree / "labs/06-ospf/07-troubleshooting"
    (d / "configs").mkdir()
    (d / "configs/r1.conf").write_text("rdma link add rxe0 type rxe netdev eth1\n")
    assert core.kernel_needs(core.find_lab("ospf-troubleshooting")) == ["rdma_rxe"]


def test_a_gateway_load_balancer_appliance_needs_geneve(tree):   # cloud-inspection: gnv0 to the GWLB (sync2:inspect)
    d = tree / "labs/06-ospf/07-troubleshooting"
    (d / "configs").mkdir()
    (d / "configs/r1.conf").write_text("ip link add gnv0 type geneve id 1 remote 10.50.5.10 dstport 6081\n")
    assert core.kernel_needs(core.find_lab("ospf-troubleshooting")) == ["geneve"]


def test_geneve_passes_the_preflight_when_loaded_or_loadable(tree, monkeypatch):
    d = tree / "labs/06-ospf/07-troubleshooting"
    (d / "configs").mkdir()
    (d / "configs/r1.conf").write_text("ip link add gnv0 type geneve id 1 remote 10.50.5.10 dstport 6081\n")
    lab = core.find_lab("ospf-troubleshooting")
    real = core.Path
    loaded = {"x": False}
    monkeypatch.setattr(core, "Path", lambda p: type("P", (), {"exists": lambda self: p == "/sys/module/geneve"
                                                               and loaded["x"]})() if str(p).startswith("/sys/module/")
                        else real(p))
    runs = []
    monkeypatch.setattr(core.subprocess, "run", lambda cmd, **kw: (runs.append(cmd), type("R", (), {"returncode": 0})())[1])
    core.kernel_preflight(lab)                                  # not loaded: modprobe loads it
    assert runs == [["modprobe", "geneve"]]
    loaded["x"], runs[:] = True, []
    core.kernel_preflight(lab)                                  # already loaded: nothing to run
    assert runs == []
    monkeypatch.setattr(core.subprocess, "run", lambda cmd, **kw: type("R", (), {"returncode": 1})())
    loaded["x"] = False
    with pytest.raises(core.LabError, match="needs the kernel modules geneve"):
        core.kernel_preflight(lab)


def test_stopping_a_lab_resets_the_clock_frequency_it_left(monkeypatch):   # Gitea #19
    calls = []
    monkeypatch.setattr(core, "_adjtimex", lambda modes=0, freq=0, tick=10000: calls.append((modes, freq, tick)) or (130.0, 10030))
    monkeypatch.setattr(core, "_lab_owns_clock_drift", lambda: True)
    assert core.clock_freq() == 3130.0                  # a tick of 10,030 is +3,000 ppm on top of the frequency
    assert core.clock_reset() == 3130.0 and calls[-1] == (0x4002, 0, 10000)
    monkeypatch.setattr(core, "_lab_owns_clock_drift", lambda: False)   # timesyncd owns it: leave it alone
    calls.clear()
    assert core.clock_reset() is None and calls == [(0, 0, 10000)]
    monkeypatch.setattr(core, "_adjtimex", lambda modes=0, freq=0, tick=10000: None)   # not Linux
    assert core.clock_reset() is None


def test_a_series_name_means_the_step_it_is_running(tree, monkeypatch):
    first = core.find_lab("ospf-adjacencies")
    assert first.id == "ospf-adjacencies-hellos"          # not running: its first lab
    monkeypatch.setattr(core, "RUN_DIR", tree / ".run")
    monkeypatch.setattr(core, "which", lambda cmd: True)
    monkeypatch.setattr(core, "running_labs", lambda every_session=False: {first.clab_name})
    first.run_dir.mkdir(parents=True)
    (first.run_dir / "step").write_text("2")
    assert core.find_lab("ospf-adjacencies").id == "ospf-adjacencies-dr-bdr"   # solve, check... act on step 2
