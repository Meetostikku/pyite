"""scripts/ci/changed-labs.py: changed files to the lab targets they affect (Gitea #1490)."""
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("changed_labs", ROOT / "scripts" / "ci" / "changed-labs.py")
cl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cl)


def group(repo, path, labs, module, images=(), kinds=(), features=(), mac=False, order=0):
    return {"labs": list(labs), "module": module, "order": order, "path": (repo / path).resolve(),
            "images": set(images), "kinds": set(kinds), "features": set(features), "mac": mac}


def fixture(tmp_path):
    for d in ["labs/ospf/dr", "labs/ospf/series/a", "labs/bgp/one", "labs/voip/sip", "labs/srl/x"]:
        (tmp_path / d).mkdir(parents=True)
    g = {
        "ospf-dr": group(tmp_path, "labs/ospf/dr", ["ospf-dr"], "ospf", ["pyite/frr:latest"], ["frr"], order=0),
        "ospf-series": group(tmp_path, "labs/ospf/series", ["s-1", "s-2", "s-3"], "ospf", ["pyite/frr:latest"],
                             ["frr", "host"], ["views"], order=1),
        "bgp-one": group(tmp_path, "labs/bgp/one", ["bgp-one"], "bgp", ["pyite/frr:latest", "pyite/host:latest"],
                         ["frr", "host"], ["flows"], order=2),
        "voip-sip": group(tmp_path, "labs/voip/sip", ["voip-sip"], "voip", ["pyite/voip:latest"], ["host"], order=3),
        "srl-x": group(tmp_path, "labs/srl/x", ["srl-x"], "srl", ["ghcr.io/nokia/srlinux:25"], ["srl"],
                       mac=True, order=4),
    }
    parents = {"frr": set(), "host": set(), "voip": {"host"}, "linux": set()}
    return g, parents


def hits(tmp_path, files, kinds=()):
    g, parents = fixture(tmp_path)
    return cl.affected(files, g, parents, set(kinds), repo=tmp_path), g


def test_lab_file_and_series_step(tmp_path):
    h, _ = hits(tmp_path, ["labs/ospf/dr/lab.yaml", "labs/ospf/series/a/configs/r1.conf"])
    assert list(h) == ["ospf-dr", "ospf-series"]
    assert h["ospf-dr"] == {"tier": 0, "why": ["labs/ospf/dr/lab.yaml"]}


def test_workbook_prose_and_unowned_files_give_nothing(tmp_path):
    h, _ = hits(tmp_path, ["labs/ospf/dr/README.md", "labs/ospf/module.yaml", "docs/X.md", "labctl/ui/app.js"])
    assert h == {}


def test_image_reaches_labs_and_images_built_from_it(tmp_path):
    h, _ = hits(tmp_path, ["images/host/Dockerfile"])
    assert set(h) == {"bgp-one", "voip-sip"}             # voip starts FROM pyite/host
    assert h["voip-sip"]["why"] == ["image pyite/voip"]
    assert cl.built_images(["images/pins/pyite-lockcheck"], {"frr": set(), "host": set()}) == {"frr", "host"}
    assert cl.built_images(["images.yaml", "images/README.md"], {"frr": set()}) == set()


def test_changed_kind(tmp_path):
    assert cl.changed_kinds({"srl": {"image": "a"}, "frr": {"x": 1}}, {"srl": {"image": "b"}, "frr": {"x": 1}}) == {"srl"}
    h, _ = hits(tmp_path, ["images.yaml"], kinds={"srl"})
    assert list(h) == ["srl-x"] and h["srl-x"]["tier"] == 2


def test_feature_module(tmp_path):
    h, _ = hits(tmp_path, ["labctl/pyite/traffic.py", "labctl/pyite/videos.py"])
    assert list(h) == ["bgp-one"] and h["bgp-one"]["why"] == ["flows: labctl/pyite/traffic.py"]


def test_core_is_a_spread_of_the_smallest_per_module(tmp_path):
    h, _ = hits(tmp_path, ["labctl/pyite/core.py"])
    assert set(h) == {"ospf-dr", "bgp-one", "voip-sip", "srl-x"}   # ospf: the one-lab target, not the series
    assert all(v["tier"] == 4 for v in h.values())


def test_tiers_order_and_reasons_merge(tmp_path):
    h, _ = hits(tmp_path, ["labctl/pyite/core.py", "images/voip/Dockerfile", "labs/bgp/one/lab.yaml"])
    assert list(h)[:2] == ["bgp-one", "voip-sip"]
    assert h["bgp-one"]["why"] == ["labs/bgp/one/lab.yaml", "spread: labctl/pyite/core.py"]


def test_plan_splits_mac_and_caps(tmp_path):
    h, g = hits(tmp_path, ["images/frr/Dockerfile", "labs/voip/sip/lab.yaml", "images.yaml"], kinds={"srl"})
    p = cl.plan(h, g, max_labs=3)
    assert p["mac"] == ["srl-x"]
    assert p["run"] == ["voip-sip", "ospf-dr", "bgp-one"]   # lab tier first, then round-robin ospf, bgp
    assert p["left"] == ["ospf-series"] and p["run_labs"] == 3
    assert cl.plan(h, g)["left"] == []                       # no cap
    assert cl.plan(h, g, max_labs=1)["run"] == ["voip-sip"]


def test_first_target_runs_even_over_the_cap(tmp_path):
    h, g = hits(tmp_path, ["labs/ospf/series/a/lab.yaml"])
    assert cl.plan(h, g, max_labs=1)["run"] == ["ospf-series"]


def test_image_parents_reads_from_lines(tmp_path):
    for name, text in {"host": "FROM alpine@sha256:abc\n", "voip": "FROM alpine AS x\nFROM pyite/host:latest\n"}.items():
        (tmp_path / name).mkdir()
        (tmp_path / name / "Dockerfile").write_text(text)
    assert cl.image_parents(tmp_path) == {"host": set(), "voip": {"host"}}
