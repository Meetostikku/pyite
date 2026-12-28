"""cloudsync export (images/auto/cloudsync/cloudsync/export.py): which AWS object lives where, for the viewer's cloud
tabs (ADR-0020), on the recorded moto 5.2.7 snapshot of test_cloudsync.py."""
import json
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
FIX = Path(__file__).parent / "fixtures/cloudsync"
sys.path.insert(0, str(REPO / "images/auto/cloudsync"))

from cloudsync import export, lab  # noqa: E402
from cloudsync.world import Numbers  # noqa: E402


@pytest.fixture
def doc():
    return export.document(json.loads((FIX / "snapshot.json").read_text()), lab.load(str(FIX / "map.yaml")), Numbers())


def test_route_tables_name_their_kernel_table(doc):
    rts = [r for r in doc["route_tables"] if r["router"] == "vrouter"]
    assert rts and all(isinstance(r["table"], int) for r in rts)
    main = next(r for r in rts if r["main"])
    assert main["kernel_name"] == "rt-main" and main["routes"][0] == {
        "dst": "10.20.0.0/16", "target": "local", "target_type": "local", "origin": "local", "state": "active",
        "kernel": "", "problem": ""}
    igw = [x for r in rts for x in r["routes"] if x["target_type"] == "internet-gateway"]
    assert igw and igw[0]["kernel"].startswith("via 10.20.255.1 dev eth6") and igw[0]["origin"] == "static"


def test_enis_and_groups(doc):
    web1 = next(e for e in doc["enis"] if e["node"] == "web1")
    assert (web1["router"], web1["router_port"], web1["ips"]) == ("vrouter", "eth1", ["10.20.1.10"])
    sg = {g["id"]: g for g in doc["security_groups"]}
    for gid in web1["groups"]:
        assert sg[gid]["chains"]["in"].endswith("_in") and "10.20.1.10" in sg[gid]["members"]


def test_transit_gateway_tables_are_vrfs_on_the_hub(doc):
    t = next(x for x in doc["tgw_route_tables"] if x["attachments"])
    assert (t["hub"], t["table"]) == ("hub", 200) and t["vrf"]
    att = {a["id"]: a for a in doc["tgw_attachments"]}
    assert att[t["attachments"][0]]["route_table"] == t["id"]


def test_items_keep_their_aws_object(doc):
    assert any("rtb-" in i["why"] for i in doc["nodes"]["vrouter"])


def test_numbers_are_never_written(tmp_path):
    f = tmp_path / "tables.json"
    f.write_text("{}")
    d = export.document(json.loads((FIX / "snapshot.json").read_text()), lab.load(str(FIX / "map.yaml")),
                        export.ReadOnlyNumbers(str(f)))
    assert f.read_text() == "{}" and all(r["table"] is None for r in d["route_tables"])
