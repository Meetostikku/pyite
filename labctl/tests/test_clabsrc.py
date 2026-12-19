"""Labs whose topology is a committed <id>.clab.yml (clabsrc.py, docs/proposals/vscode-containerlab.md):
PYITE reads the same file the containerlab VS Code extension deploys, a prefixed session gets a renamed
copy, and the workbook becomes a containerlab lab guide with its commands unchanged."""
import yaml

from pyite import clabguide, clabsrc, core

LAB = "routing-redistribution-frr"


def lab(monkeypatch, prefix=None):
    if prefix:
        monkeypatch.setenv(core.PREFIX_ENV, prefix)
    else:
        monkeypatch.delenv(core.PREFIX_ENV, raising=False)
    return core.find_lab(LAB)


def test_the_topology_comes_from_the_committed_file(monkeypatch):
    l = lab(monkeypatch)
    assert l.clab_source and l.clab_source.name == f"{LAB}.clab.yml"
    assert "topology" not in (l.path / "lab.yaml").read_text().split("\nipam:")[0]
    assert set(l.nodes) == {"h1", "r1", "r2", "r3", "r4", "h2"}
    assert l.nodes["r1"] == {"kind": "frr", "config": "r1.conf", "label": "FRR · west · OSPF",
                             "exec": ["ip link set eth1 mtu 1500", "ip link set eth2 mtu 1500"], "pos": [220, 200]}
    assert l.nodes["h1"] == {"kind": "host", "config": "h1.sh", "label": "h1 · west office", "pos": [60, 200]}
    assert [x.id for x in l.links][:2] == ["h1:eth1--r1:eth3", "r1:eth1--r2:eth1"]


def test_labctl_deploys_that_file_as_it_is(monkeypatch):
    l = lab(monkeypatch)
    assert l.topo_file == l.clab_source
    assert core.render(l) == l.clab_source


def test_a_prefixed_session_gets_a_renamed_copy_with_absolute_binds(monkeypatch, tmp_path):
    l = lab(monkeypatch, "fx1")
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    assert l.topo_file == tmp_path / f"fx1--{LAB}" / "topology.clab.yml"
    raw = yaml.safe_load(core.render(l).read_text())
    assert raw["name"] == f"fx1--{LAB}"
    r1 = raw["topology"]["nodes"]["r1"]
    assert r1["binds"] == [f"{l.cfg_dir / 'r1.conf'}:{clabsrc.START_FRR}:ro"]
    assert r1["labels"][core.PREFIX_LABEL] == "fx1"
    assert yaml.safe_load(l.clab_source.read_text())["name"] == LAB    # the committed file is untouched


def test_groups_merge_like_containerlab(tmp_path):
    raw = {"topology": {"groups": {"g": {"kind": "linux", "labels": {"nf-kind": "host", "a": 1},
                                         "exec": ["G"], "binds": ["a:/a"], "env": {"X": "g"}}},
                        "nodes": {"n": {"group": "g", "labels": {"b": 2}, "exec": ["N"], "binds": ["b:/b"],
                                        "env": {"Y": "n"}}}}}
    m = clabsrc.merged_nodes(raw)["n"]
    assert m["exec"] == ["G", "N"] and m["binds"] == ["a:/a", "b:/b"]          # containerlab 0.83: group first
    assert m["labels"] == {"nf-kind": "host", "a": 1, "b": 2} and m["env"] == {"X": "g", "Y": "n"}
    assert m["kind"] == "linux"


def test_every_frr_node_names_its_daemons(monkeypatch):
    l = lab(monkeypatch)
    raw = yaml.safe_load(l.clab_source.read_text())
    want = core.frr_daemons(l)
    for n, spec in raw["topology"]["nodes"].items():
        if l.nodes[n]["kind"] == "frr":
            assert set(spec["env"]["PYITE_FRR_DAEMONS"].split()) == want[n], n


def test_guide_blocks_keep_their_commands(monkeypatch):
    l = lab(monkeypatch)
    b = clabguide._block
    assert b(l, "bash on:h1", "ping -c3 192.168.1.1\n") == "```sh terminal=h1\nping -c3 192.168.1.1\n```"
    assert b(l, "bash on:r1", "ip -br addr\nip route\n") == "```sh exec=r1\nsh -c 'ip -br addr\nip route'\n```"
    # router commands as the learner types them: into vtysh in the node's terminal, then back out (user, Dec 12)
    assert b(l, "on:r3", "configure terminal\nip route 192.168.1.0/24 10.0.3.0\nend\n") == \
        "```sh terminal=r3\nvtysh\nconfigure terminal\nip route 192.168.1.0/24 10.0.3.0\nend\nexit\n```"
    assert b(l, "on:r2,r3", "show ip route\n") == \
        "```sh terminal=r2\nvtysh\nshow ip route\nexit\n```\n\n```sh terminal=r3\nvtysh\nshow ip route\nexit\n```"
    assert b(l, "bash on:r1", "vtysh -c 'show ip ospf neighbor'\nvtysh -c \"show ip route\"\n") == \
        "```sh terminal=r1\nvtysh\nshow ip ospf neighbor\nshow ip route\nexit\n```"
    assert "vtysh -c" in b(l, "bash on:r1", "vtysh -c 'show ip route json' | jq .\n")   # a script stays a script
    assert b(l, "bash on:h1", "echo <answer> > /root/answers/x\n") == "```sh\necho <answer> > /root/answers/x\n```"
    assert b(l, "text", "64 bytes from\n") == "```text\n64 bytes from\n```"
    assert "PYITE UI" in b(l, "show", "anything\n")


def test_details_boxes_become_plain_markdown_and_answers_move_to_the_end():
    readme = ("Intro\n\n"
              '<details class="deeper"><summary>Going deeper: why</summary>\n\nBecause.\n\n</details>\n\n'
              "1. Predict it.\n\n"
              '   <details class="deeper"><summary>Answer</summary>\n\n   It is 45.\n   Twice.\n\n   </details>\n')
    out = clabguide._details(readme)
    assert "<details" not in out and "<summary" not in out and "</details>" not in out
    assert "**Going deeper: why**\n\nBecause." in out
    assert "   *Answer 1: in the last step, Answers.*" in out and "45" not in out.split("## Answers")[0]
    assert out.endswith("## Answers\n\n**Answer 1.** It is 45.\nTwice.\n")


def test_do_the_same_on_another_router_gets_its_own_block():
    body = ("```on:r2\nconfigure terminal\nend\n```\n\n```vendors\nios-xe: {}\n```\n\n"
            "Do the same on `r3` (the commands are identical). Wait a bit, then:\n\n```on:r3\nshow ip route\n```\n\n"
            "```bash on:h1\nping -c1 10.0.0.1\n```\n\nDo the same on the west side, on `r1`.\n")
    out = clabguide._repeats(body)
    assert ("Do the same on `r3` (the commands are identical):\n\n```on:r3\nconfigure terminal\nend\n```"
            "\n\nWait a bit, then:\n\n```on:r3\nshow ip route") in out
    assert out.endswith("Do the same on the west side, on `r1`.\n")      # other wording stays prose
    assert clabguide._repeats("```on:r1\nx\n```\n\nDo the same on `r2` and `r3`, then:\n").endswith(
        "Do the same on `r2` and `r3`:\n\n```on:r2,r3\nx\n```\n\nThen:\n")


def test_the_guide_has_no_note_for_authors_in_its_text(monkeypatch):
    g = clabguide.guide(lab(monkeypatch))
    front, text = g.split("---\n", 2)[1:]
    assert "labctl guide" in front and "labctl guide" not in text


def test_the_guide_and_buttons_match_the_readme(monkeypatch):
    l = lab(monkeypatch)
    guide = l.clab_source.with_name(f"{LAB}.clab.md")
    assert guide.read_text() == clabguide.guide(l), f"run: labctl guide {LAB} --write"
    ann = clabsrc.read_annotations(l.clab_source)
    assert {b["id"] for b in ann["scriptButtonAnnotations"]} >= {"pyite-check", "pyite-solve", "pyite-reset"}
    assert {a["id"] for a in ann["nodeAnnotations"]} == set(l.nodes)


# ---- every lab (ADR-0016)

def _labs():
    seen = {}
    for lab in core.all_labs(include_off=True):
        if lab.nodes and lab.clab_source and lab.clab_source not in seen:
            seen[lab.clab_source] = lab
    return list(seen.values())


def test_every_course_lab_has_its_topology_in_a_clab_file():
    labs = [l for l in core.all_labs(include_off=True) if l.nodes]
    assert labs and all(l.clab_source for l in labs), [l.id for l in labs if not l.clab_source][:5]
    assert not [l.id for l in labs if "topology" in core._raw_topology_keys(l)]


def test_every_committed_file_is_what_labctl_writes():
    stale = {l.id: clabsrc.drift(l)[:1] for l in _labs() if clabsrc.drift(l)}
    assert stale == {}


def test_every_guide_is_what_labctl_writes():
    stale = [l.id for l in _labs() if l.clab_source.with_name(l.clab_source.name.removesuffix(".clab.yml") + ".clab.md")
             .read_text() != clabguide.guide(l)]
    assert stale == [], "run: labctl guide <lab> --write"


def test_srl_nodes_start_from_their_startup_config():
    lab = next(l for l in _labs() if any(s["kind"] == "srl" and s.get("config") for s in l.nodes.values()))
    raw = yaml.safe_load(lab.clab_source.read_text())
    n = next(n for n, s in lab.nodes.items() if s["kind"] == "srl" and s.get("config"))
    m = clabsrc.merged_nodes(raw)[n]
    assert m["kind"] == "nokia_srlinux" and m["startup-config"].endswith("configs/" + lab.nodes[n]["config"])


def test_every_bind_and_startup_config_names_a_file_that_exists():
    missing = []
    for lab in _labs():
        for n, m in clabsrc.merged_nodes(yaml.safe_load(lab.clab_source.read_text())).items():
            srcs = [b.split(":")[0] for b in m.get("binds") or []] + ([m["startup-config"]] if m.get("startup-config") else [])
            missing += [f"{lab.id}/{n}: {s}" for s in srcs if not (lab.clab_source.parent / s).exists()]
    assert missing == []


def test_kube_hosts_keep_their_management_route_and_voip_hosts_their_image():
    k = core.find_lab("platform-kubernetes-pods")
    assert k.nodes["cp"].get("mgmt_default") and k.nodes["cp"]["image"] == "pyite/kube:latest"
    v = core.find_lab("voip-sip-registration-and-first-call")
    assert v.nodes["pbx"]["image"] == "pyite/voip:latest"


def test_a_series_has_one_file_and_one_guide_for_all_its_labs():
    lab = next(l for l in _labs() if l.series)
    assert lab.clab_source.parent == lab.series["path"] and lab.clab_source.name == f"{lab.series['id']}.clab.yml"
    g = clabguide.guide(lab)
    steps = core.load_series(lab.series["path"])
    assert all(f"## Lab {i} of {len(steps)}: {s.title}" in g for i, s in enumerate(steps, 1))
    ids = {b["id"]: b["script"] for b in clabguide.annotations(lab, {})["scriptButtonAnnotations"]}
    assert ids["pyite-next"] == f"sudo labctl next {lab.series['id']}"
    assert ids["pyite-check"] == f"sudo labctl check {lab.series['id']}"


def test_a_pack_deploys_what_labctl_read_never_its_own_file(tmp_path, monkeypatch):
    """A pack's .clab.yml could ask containerlab for anything (a host mount, privileged): labctl deploys
    its own rendering of the nodes it read and reviewed (packs.asks), not the file."""
    import shutil
    src = core.find_lab("routing-redistribution-frr")
    d = tmp_path / "packs" / "p1" / "redist"
    shutil.copytree(src.path, d)
    shutil.copytree(src.cfg_dir, d / "configs", dirs_exist_ok=True)
    f = d / src.clab_source.name
    raw = yaml.safe_load(f.read_text())
    raw["topology"]["nodes"]["r1"]["binds"].append("/:/host")
    raw["topology"]["nodes"]["r1"]["privileged"] = True
    f.write_text(yaml.safe_dump(raw))
    monkeypatch.setattr(core, "RUN_DIR", tmp_path / "run")
    lab = core.load_lab(d)
    assert lab.topo_file != lab.clab_source
    out = yaml.safe_load(core.render(lab).read_text())["topology"]["nodes"]["r1"]
    assert "/:/host" not in out["binds"] and "privileged" not in out
    from pyite import packs
    assert any("won't deploy" in a for a in packs.asks(lab))


def test_systemd_images_start_their_script_through_pyite_init():
    """#852: on the systemd images the setup script runs through the image's pyite-init (it leaves the
    container's top cgroup and waits for systemd); every other host image keeps bash /pyite-init.sh."""
    from pyite import clabsrc
    assert clabsrc.init_exec("pyite/linux:latest") == "pyite-init"
    assert clabsrc.init_exec("pyite/linux-el:latest") == "pyite-init"
    assert clabsrc.init_exec("pyite/auto:latest") == "pyite-init"   # #1006: built FROM pyite/linux
    assert clabsrc.init_exec("pyite/webapp:latest") == "pyite-init"   # #1029: built FROM pyite/linux too
    assert clabsrc.init_exec("pyite/host:latest") == "bash /pyite-init.sh"
    assert clabsrc.init_exec(None) == "bash /pyite-init.sh"


def test_guide_on_a_reading_says_it_has_none(capsys):   # #834
    from types import SimpleNamespace
    from pyite import cli
    assert cli.cmd_guide(SimpleNamespace(lab="bash-primer", write=True)) == 0
    assert "is a reading" in capsys.readouterr().out
