"""The builder saves only the node settings an imported pack may use without asking (Gitea #82).

One allowlist (packs.SAFE_NODE_KEYS) for both: anything else reaches past the lab (host mounts, another
image, ports, the container's command or management address). Checked on what each node will run with,
so topology.defaults can't carry a refused key in.
"""
import pytest

from pyite import builder, core, packs
from test_layout import tree  # noqa: F401  (the temporary course tree fixture)


def save(nodes, **topo):
    return builder.save({"id": "keys", "topology": {"nodes": nodes, "links": [], **topo}}, "blank")


def test_one_allowlist():
    assert builder.SAFE_NODE_KEYS is packs.SAFE_NODE_KEYS
    assert builder.SAFE_TOPO_KEYS is packs.SAFE_TOPO_KEYS


def test_plain_nodes_save(tree):
    r = save({"r1": {"kind": "frr", "pos": [1, 2], "label": "edge"}, "h1": {"kind": "host"}})
    lab = core.find_lab(r["id"])
    assert set(lab.nodes) == {"r1", "h1"}


@pytest.mark.parametrize("key", sorted(core.PASSTHROUGH - packs.SAFE_NODE_KEYS) + ["network-mode", "privileged"])
def test_node_keys_past_the_lab_refused(tree, key):
    with pytest.raises(core.LabError, match=key):
        save({"r1": {"kind": "frr", key: "x"}})
    assert not list((tree / "packs").rglob("lab.yaml"))   # nothing saved


@pytest.mark.parametrize("key", ["binds", "image", "cmd", "mgmt-ipv4"])
def test_defaults_cannot_carry_a_refused_key(tree, key):
    # topology.defaults is merged into every node when the lab loads (core.load_lab_data)
    with pytest.raises(core.LabError, match=key):
        save({"r1": {"kind": "frr"}}, defaults={key: ["/:/host"] if key == "binds" else "x"})
    assert not list((tree / "packs").rglob("lab.yaml"))


def test_safe_defaults_save(tree):
    r = save({"r1": {}}, defaults={"kind": "frr", "env": {"A": "1"}})
    assert core.find_lab(r["id"]).nodes["r1"]["env"] == {"A": "1"}


def test_unknown_topology_keys_refused(tree):
    with pytest.raises(core.LabError, match="mgmt"):
        save({"r1": {"kind": "frr"}}, mgmt={"network": "host"})


@pytest.mark.parametrize("bad", [["binds"], "binds", 3])
def test_node_settings_must_be_a_mapping(tree, bad):
    with pytest.raises(core.LabError):
        save({"r1": bad})


def test_every_packs_safe_key_is_known_to_render():
    # the allowlist names settings PYITE itself reads or passes on; a typo there would refuse nothing
    pyite_own = {"kind", "config", "label", "pos", "level", "role", "init", "group", "description", "note"}
    assert packs.SAFE_NODE_KEYS <= core.PASSTHROUGH | pyite_own
