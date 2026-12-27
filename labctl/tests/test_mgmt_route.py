"""Linux nodes lose their management-network default route once deployed (#90, #67): lab traffic with no
route of its own must be dropped, not leave over eth0. A node that needs it opts out with mgmt_default."""
import yaml

import pytest
from conftest import committed_nodes, lab_yaml_form

from pyite import core


@pytest.fixture(params=["clab", "rendered"])
def nodes_of(request, tmp_path, monkeypatch):
    """The nodes as deployed: from the lab's .clab.yml, or rendered by labctl from a lab.yaml topology."""
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)

    def get(lab_id):
        lab = core.find_lab(lab_id)
        if request.param == "clab":
            return committed_nodes(lab), lab
        return yaml.safe_load(core.render(lab_yaml_form(lab)).read_text())["topology"]["nodes"], lab
    return get


def test_frr_and_host_nodes_drop_the_management_default(nodes_of):
    nodes, lab = nodes_of("ospf-adjacencies-hellos")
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


def test_a_node_can_keep_it(nodes_of):
    nodes, lab = nodes_of("platform-kubernetes-pods")
    for n in ("cp", "w1", "w2"):
        assert core.MGMT_CUT not in nodes[n].get("exec", []), n
    assert core.MGMT_CUT in nodes["client"]["exec"]
