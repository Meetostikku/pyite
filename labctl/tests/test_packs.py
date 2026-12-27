"""P06 lab sharing: export a lab or pack as one file, and import it safely (packs.py)."""
import io
import tarfile

import pytest

from pyite import core, packs
from pyite.core import LabError

STP = "switching-spanning-tree-root"


@pytest.fixture
def packdir(tmp_path, monkeypatch):
    d = tmp_path / "packs"
    d.mkdir()
    monkeypatch.setattr(core, "PACKS_DIR", d)
    monkeypatch.setattr(core, "_SETTINGS", (None, {}))
    monkeypatch.setattr(core, "SETTINGS", tmp_path / "settings.yaml")
    return d


def tgz(files: dict, links: dict | None = None) -> bytes:
    """A hand-made archive: {name: text} files, {name: target} symlinks."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as t:
        for name, text in files.items():
            raw = text.encode()
            info = tarfile.TarInfo(name)
            info.size = len(raw)
            t.addfile(info, io.BytesIO(raw))
        for name, target in (links or {}).items():
            info = tarfile.TarInfo(name)
            info.type, info.linkname = tarfile.SYMTYPE, target
            t.addfile(info)
    return buf.getvalue()


def tiny_pack(pid="tiny", node_extra=""):
    lab = ("title: Tiny\nlevel: beginner\nsummary: two routers\nduration: 10\n"
           "topology:\n  nodes:\n    r1: {kind: frr" + node_extra + "}\n    r2: {kind: frr}\n"
           "  links:\n    - r1:eth1 -- r2:eth1\n")
    return tgz({f"{pid}/pack.yaml": f"id: {pid}\ntitle: Tiny pack\n",
                f"{pid}/01-labs/module.yaml": "title: Tiny\n",
                f"{pid}/01-labs/01-pair/lab.yaml": lab,
                f"{pid}/01-labs/01-pair/README.md": "# Tiny\n"})


# ---------------------------------------------------------------- export, then import

def test_a_series_step_exports_its_whole_series_and_imports_clean(packdir):
    data, name = packs.export(STP)
    assert name == "spanningtree.pyite.tgz"
    r = packs.stage(data)
    assert [l["id"] for l in r["labs"]] == ["spanningtree.switching-spanning-tree-root",
                                            "spanningtree.switching-spanning-tree-costs",
                                            "spanningtree.switching-spanning-tree-guards"]
    assert r["problems"] == {} and r["asks"] == {} and not r["exists"]
    done = packs.commit(r["token"])
    assert done["id"] == "spanningtree" and (packdir / "spanningtree" / "pack.yaml").is_file()
    assert "spanningtree.switching-spanning-tree-root" in {l.id for l in core.all_labs()}
    # the workbook names the lab by its new id
    readme = next((packdir / "spanningtree").rglob("root/README.md")).read_text()   # NN- gone on import (ADR-0017)
    assert "labctl check spanningtree.switching-spanning-tree-root" in readme
    assert f"labctl check {STP}" not in readme
    assert not any((packdir / ".incoming").iterdir())


def test_a_pack_exports_under_another_id(packdir):
    packs.commit(packs.stage(packs.export(STP)[0])["token"])
    data, name = packs.export("spanningtree", as_id="stp2")
    r = packs.stage(data)
    assert name == "stp2.pyite.tgz" and r["labs"][0]["id"] == "stp2.switching-spanning-tree-root" and not r["problems"]


def test_importing_twice_needs_replace_or_another_name(packdir):
    data, _ = packs.export(STP)
    packs.commit(packs.stage(data)["token"])
    r = packs.stage(data)
    assert r["exists"]
    with pytest.raises(LabError, match="already installed"):
        packs.commit(r["token"])
    assert packs.commit(r["token"], as_id="spanning2")["id"] == "spanning2"
    r = packs.stage(data)
    assert packs.commit(r["token"], replace=True)["id"] == "spanningtree"


def test_my_is_reserved(packdir):
    r = packs.stage(tiny_pack("my"))
    assert r["reserved"]
    with pytest.raises(LabError, match="your own labs"):
        packs.commit(r["token"])


def test_remove_deletes_a_pack_but_never_my_labs(packdir):
    packs.commit(packs.stage(tiny_pack())["token"])
    with pytest.raises(LabError):
        packs.remove("my")
    packs.remove("tiny")
    assert not (packdir / "tiny").exists()
    with pytest.raises(LabError, match="no pack"):
        packs.remove("tiny")


def test_discard_and_expired_tokens(packdir):
    r = packs.stage(tiny_pack())
    packs.discard(r["token"])
    with pytest.raises(LabError, match="expired"):
        packs.commit(r["token"])
    with pytest.raises(LabError, match="bad import token"):
        packs.commit("../../etc")


# ---------------------------------------------------------------- what a pack asks for

def test_settings_outside_the_containers_need_allow(packdir):
    r = packs.stage(tiny_pack(node_extra=", binds: ['/:/host'], ports: ['80:80'], image: 'evil/box'"))
    asks = r["asks"][r["labs"][0]["id"]]
    assert any("binds" in a and "/:/host" in a for a in asks)
    assert any(a.startswith("node r1: ports") for a in asks) and any("image: evil/box" in a for a in asks)
    with pytest.raises(LabError, match="allow"):
        packs.commit(r["token"])
    assert packs.commit(r["token"], allow=True)["id"] == "tiny"


def test_safe_settings_ask_for_nothing(packdir):
    r = packs.stage(tiny_pack(node_extra=", label: R1, pos: [1, 2], exec: ['ip link'], env: {A: b}"))
    assert r["asks"] == {}


def test_a_config_outside_configs_is_flagged(packdir):
    r = packs.stage(tiny_pack(node_extra=", config: ../../../../etc/shadow"))
    assert any("not a file in the lab's configs/" in a for a in r["asks"][r["labs"][0]["id"]])


def test_unknown_kinds_are_flagged(packdir):
    r = packs.stage(tiny_pack(node_extra=", kind: linux"))
    assert any("kind 'linux'" in a for a in r["asks"][r["labs"][0]["id"]])


# ---------------------------------------------------------------- archives that are refused

@pytest.mark.parametrize("files,links,why", [
    ({"tiny/pack.yaml": "id: tiny\n", "tiny/../../escape.txt": "x"}, None, "outside"),
    ({"/etc/cron.d/x": "x"}, None, "outside"),
    ({"tiny/pack.yaml": "id: tiny\n"}, {"tiny/link": "/etc/passwd"}, "link"),
    ({"tiny/pack.yaml": "id: tiny\n", "other/pack.yaml": "id: other\n"}, None, "one top folder"),
    ({"tiny/README.md": "no pack.yaml"}, None, "pack.yaml"),
    ({"Bad-Name/pack.yaml": "id: x\n"}, None, "not a pack id"),
])
def test_unsafe_archives_are_refused(packdir, files, links, why):
    with pytest.raises(LabError, match=why):
        packs.stage(tgz(files, links))
    assert not (packdir / "escape.txt").exists() and not (packdir.parent / "escape.txt").exists()
    assert not (packdir / ".incoming").exists() or not any((packdir / ".incoming").iterdir())


def test_not_a_tar_file(packdir):
    with pytest.raises(LabError, match="not a PYITE pack"):
        packs.stage(b"hello, not gzip")


def test_too_big_unpacked(packdir, monkeypatch):
    monkeypatch.setattr(packs, "MAX_UNPACKED", 100)
    with pytest.raises(LabError, match="unpacks to more"):
        packs.stage(tgz({"tiny/pack.yaml": "id: tiny\n", "tiny/big": "x" * 200}))


def test_a_pack_with_no_labs_is_refused(packdir):
    with pytest.raises(LabError, match="no labs"):
        packs.stage(tgz({"tiny/pack.yaml": "id: tiny\n"}))


def test_fetch_takes_only_http(packdir):
    for bad in ("file:///etc/passwd", "ftp://x/y", "/etc/passwd"):
        with pytest.raises(LabError, match="http"):
            packs.fetch(bad)
