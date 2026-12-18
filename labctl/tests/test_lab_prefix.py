"""Per-session lab names (PYITE_LAB_PREFIX, Gitea #252): two sessions run the same lab without colliding,
and a session without a prefix (a learner, the web UI) sees and stops only unprefixed labs."""
import pytest

from pyite import core, history


def plain_and_series():
    labs = core.all_labs()
    plain = next(l for l in labs if not l.series and l.nodes and not l.reading)
    step = next(l for l in labs if l.series and l.nodes)
    return plain, step


def test_unset_keeps_todays_names(monkeypatch):
    monkeypatch.delenv(core.PREFIX_ENV, raising=False)
    plain, step = plain_and_series()
    node = next(iter(plain.nodes))
    assert plain.clab_name == plain.id and step.clab_name == step.series["id"]
    assert plain.container(node) == f"nf-{plain.id}-{node}"
    assert plain.run_dir == core.RUN_DIR / plain.id


def test_a_prefix_names_the_topology_containers_and_run_dir(monkeypatch):
    monkeypatch.setenv(core.PREFIX_ENV, "fx1")
    plain, step = plain_and_series()
    node = next(iter(plain.nodes))
    assert plain.clab_name == f"fx1--{plain.id}" and step.clab_name == f"fx1--{step.series['id']}"
    assert plain.container(node) == f"nf-fx1--{plain.id}-{node}"
    assert plain.run_dir == core.RUN_DIR / f"fx1--{plain.id}"
    assert core.unscoped(plain.clab_name) == plain.id
    assert core.unscoped(plain.id) == plain.id


@pytest.mark.parametrize("bad", ["FX", "a-b", "a--b", "x" * 13, "../x", "a b"])
def test_a_bad_prefix_is_refused(monkeypatch, bad):
    monkeypatch.setenv(core.PREFIX_ENV, bad)
    with pytest.raises(core.LabError):
        core.lab_prefix()


def test_render_labels_every_node_with_the_session(monkeypatch, tmp_path):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    plain, _ = plain_and_series()
    monkeypatch.setenv(core.PREFIX_ENV, "ci")
    topo = core.yaml.safe_load(core.render(plain).read_text())
    assert topo["name"] == f"ci--{plain.id}" and topo["prefix"] == "nf"
    assert all(n["labels"]["pyite-prefix"] == "ci" for n in topo["topology"]["nodes"].values())
    # no fixed management address: containerlab gives each copy its own on the shared clab network
    assert not any("mgmt-ipv4" in n or "mgmt-ipv6" in n for n in topo["topology"]["nodes"].values())
    monkeypatch.delenv(core.PREFIX_ENV)
    topo = core.yaml.safe_load(core.render(plain).read_text())
    assert not any("pyite-prefix" in n["labels"] for n in topo["topology"]["nodes"].values())


PS = "\n".join([
    "bgp-ebgp\t", "bgp-ebgp\t",                       # a learner's lab
    "fx1--bgp-ebgp\tfx1", "fx1--bgp-ebgp\tfx1",       # the same lab, session fx1
    "ci--bgp-ebgp\tci", "ci--bgp-ebgp\t",             # session ci; a helper container without the label
    "\t",                                             # edgeshark and other containers
])


def test_each_session_sees_only_its_own_labs():
    assert core.parse_running(PS, "") == {"bgp-ebgp"}
    assert core.parse_running(PS, "fx1") == {"fx1--bgp-ebgp"}
    assert core.parse_running(PS, "ci") == {"ci--bgp-ebgp"}
    assert core.parse_running(PS, None) == {"bgp-ebgp", "fx1--bgp-ebgp", "ci--bgp-ebgp"}


def test_recorders_of_another_session_are_left_alone(tmp_path):
    rec = "/home/u/pyite/labctl/pyite/recorder.py"
    for pid, argv in {101: ["python3", rec, "routing-vrrp"], 102: ["python3", rec, "routing-vrrp", "fx1"],
                      103: ["python3", rec, "routing-vrrp", "ci"]}.items():
        (tmp_path / str(pid)).mkdir()
        (tmp_path / str(pid) / "cmdline").write_bytes(b"\0".join(a.encode() for a in argv) + b"\0")
    assert history.recorder_pids("routing-vrrp", tmp_path, prefix="") == [101]
    assert history.recorder_pids("routing-vrrp", tmp_path, prefix="fx1") == [102]


def test_sudo_keeps_the_prefix(monkeypatch):
    from pyite import cli
    seen = {}
    monkeypatch.setenv(core.PREFIX_ENV, "fx1")
    monkeypatch.delenv("PYITE_PACKS", raising=False)
    monkeypatch.setattr(cli.os, "geteuid", lambda: 1000)
    monkeypatch.setattr(cli.os, "execvp", lambda f, argv: seen.setdefault("argv", argv) and (_ for _ in ()).throw(SystemExit))
    with pytest.raises(SystemExit):
        cli.main(["status"])
    assert seen["argv"][:2] == ["sudo", "--preserve-env=PYITE_LAB_PREFIX"]


def test_the_ui_gets_each_labs_container_names(monkeypatch):
    """The capture panel's Wireshark link names a node's container (#255): a series step's is its series'."""
    from pyite import ui_server
    monkeypatch.setattr(core, "running_labs", lambda every_session=False: set())
    monkeypatch.delenv(core.PREFIX_ENV, raising=False)
    plain, step = plain_and_series()
    assert ui_server.lab_detail(step)["container_prefix"] == f"nf-{step.series['id']}-"
    assert ui_server.lab_detail(plain)["container_prefix"] == f"nf-{plain.id}-"
    js = (core.REPO / "labctl" / "ui" / "app.js").read_text()
    assert "lab.container_prefix" in js and "name: `nf-${lab.id}-${l.a}`" not in js
