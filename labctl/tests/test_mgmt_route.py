"""Linux nodes lose their management-network default route once deployed (#90, #67): lab traffic with no
route of its own must be dropped, not leave over eth0. A node that needs it opts out with mgmt_default."""
import yaml

from pyite import core


def _nodes(lab_id, tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    lab = core.find_lab(lab_id)
    return yaml.safe_load(core.render(lab).read_text())["topology"]["nodes"], lab


def test_frr_and_host_nodes_drop_the_management_default(tmp_path, monkeypatch):
    nodes, lab = _nodes("ospf-adjacencies-hellos", tmp_path, monkeypatch)
    linux = [n for n, spec in lab.nodes.items() if spec["kind"] in ("frr", "host")]
    assert linux
    for n in linux:
        ex = nodes[n].get("exec", [])
        assert core.MGMT_CUT in ex, n
        if "bash /pyite-init.sh" in ex:   # before the lab's own init, which may set a default of its own
            assert ex.index(core.MGMT_CUT) < ex.index("bash /pyite-init.sh")
    for n, spec in lab.nodes.items():
        if spec["kind"] == "srl":   # SR Linux keeps management in its own network-instance
            assert core.MGMT_CUT not in nodes[n].get("exec", [])


def test_a_node_can_keep_it(tmp_path, monkeypatch):
    nodes, lab = _nodes("platform-kubernetes-pods", tmp_path, monkeypatch)
    for n in ("cp", "w1", "w2"):
        assert core.MGMT_CUT not in nodes[n].get("exec", []), n
    assert core.MGMT_CUT in nodes["client"]["exec"]
