"""Plugins (ADR-0021): entry-point discovery, importers, lesson generators, settings, panels' static files.

A fake plugin is "installed" by putting a module and its .dist-info (entry_points.txt) on sys.path, the way pip
leaves an installed package. Fixture packs only, never labs/.
"""
import http.client
import io
import json
import sys
import tarfile
import textwrap
import threading
from http.server import ThreadingHTTPServer

import pytest

from pyite import core, packs, plugins, ui_server
from pyite.core import LabError

PLUGIN = '''
from pathlib import Path

LAB = """title: Pair
level: foundation
objectives: [ping across the link]
summary: two routers
duration: 10
topology:
  nodes:
    r1: {kind: frr}
    r2: {kind: frr}
  links:
    - r1:eth1 -- r2:eth1
"""

README = """# Pair

## Scenario

Two routers on one link.

## Verify

```
labctl check PACK.net-pair
```

## Further consideration

Nothing more.

## Reference

None.
"""


class Importer:
    title = "Dummy importer"
    params = {"type": "object", "properties": {"pack": {"type": "string"}}}
    settings = {"type": "object", "properties": {"url": {"type": "string"},
                                                 "token": {"type": "string", "format": "secret"}}}

    def run(self, dest, params, settings, log):
        root = Path(dest) / params.get("pack", "dummy")
        (root / "net" / "pair").mkdir(parents=True)
        (root / "pack.yaml").write_text(f"id: {root.name}\\ntitle: Dummy pack\\n")
        (root / "net" / "module.yaml").write_text("title: Net\\nlabs:\\n  - pair\\n")
        (root / "net" / "pair" / "lab.yaml").write_text(LAB)
        (root / "net" / "pair" / "README.md").write_text(README.replace("PACK", root.name))
        log("wrote " + root.name)


class Broken:
    title = "Writes a lab that does not validate"

    def run(self, dest, params, settings, log):
        Importer().run(dest, {"pack": "broken"}, settings, log)
        f = Path(dest) / "broken" / "net" / "pair" / "lab.yaml"
        f.write_text(f.read_text() + "checks:\\n  - name: no command\\n")


class Generator:
    title = "Dummy lessons"

    def generate(self, lab_dir, settings, log):
        f = Path(lab_dir) / "README.md"
        f.write_text(f.read_text().replace("Two routers on one link.", "A generated workbook."))


class BadGenerator:
    title = "Breaks the lab"

    def generate(self, lab_dir, settings, log):
        f = Path(lab_dir) / "lab.yaml"
        f.write_text(f.read_text() + "checks:\\n  - name: no command\\n")
        (Path(lab_dir) / "README.md").write_text("# Broken\\n")


class Ui:
    title = "Dummy panel"
    static = Path(__file__).parent / "dummy_static"
    panels = [{"id": "main", "title": "Dummy panel", "module": "panel.js"}]


importer, broken, generator, bad_generator, ui = Importer(), Broken(), Generator(), BadGenerator(), Ui()


def explode():
    raise RuntimeError("cannot start")
'''

ENTRY_POINTS = """\
[pyite.importers]
dummy = dummyplug:importer
broken = dummyplug:broken
boom = dummyplug:explode_missing

[pyite.lesson_generators]
dummy = dummyplug:generator
badgen = dummyplug:bad_generator

[pyite.ui]
dummy = dummyplug:ui
"""


@pytest.fixture
def packdir(tmp_path, monkeypatch):
    d = tmp_path / "packs"
    d.mkdir()
    monkeypatch.setattr(core, "PACKS_DIR", d)
    monkeypatch.setattr(core, "RUN_DIR", tmp_path / "run")
    monkeypatch.setattr(core, "_SETTINGS", (None, {}))
    monkeypatch.setattr(core, "SETTINGS", tmp_path / "settings.yaml")
    core._LABS["key"] = None
    yield d
    core._LABS["key"] = None


@pytest.fixture
def none_installed(monkeypatch):
    monkeypatch.setattr(plugins.metadata, "entry_points", lambda group: [])
    plugins.discover(refresh=True)
    yield
    plugins._CACHE = None


@pytest.fixture
def installed(tmp_path, monkeypatch, packdir):
    site = tmp_path / "site"
    (site / "dummyplug-0.1.dist-info").mkdir(parents=True)
    (site / "dummyplug-0.1.dist-info" / "METADATA").write_text("Metadata-Version: 2.1\nName: dummyplug\nVersion: 0.1\n")
    (site / "dummyplug-0.1.dist-info" / "entry_points.txt").write_text(ENTRY_POINTS)
    (site / "dummyplug.py").write_text(PLUGIN)
    (site / "dummy_static").mkdir()
    (site / "dummy_static" / "panel.js").write_text("export function mount(el) { el.textContent = 'hello'; }\n")
    (tmp_path / "secret.txt").write_text("outside the static folder")
    real = plugins.metadata.entry_points
    # only this fake site: other packages installed in the test environment must not leak in
    monkeypatch.setattr(plugins.metadata, "entry_points",
                        lambda group: [e for e in real(group=group) if e.value.startswith("dummyplug:")])
    monkeypatch.syspath_prepend(str(site))
    sys.modules.pop("dummyplug", None)
    plugins.discover(refresh=True)
    yield site
    plugins._CACHE = None
    sys.modules.pop("dummyplug", None)


# ---------------------------------------------------------------- with none installed nothing changes

def test_none_installed_lists_nothing(none_installed):
    assert plugins.listing() == {"plugins": [], "errors": {}}
    with pytest.raises(LabError):
        plugins.import_from("dummy")
    assert plugins.static_file("dummy", "panel.js") is None


def test_none_installed_cli(none_installed, capsys):
    from pyite import cli
    cli.cmd_plugins(None)
    assert capsys.readouterr().out == "no plugins installed\n"


# ---------------------------------------------------------------- discovery

def test_discovery_and_a_broken_plugin_is_reported_not_fatal(installed):
    d = plugins.listing()
    assert [p["name"] for p in d["plugins"]] == ["badgen", "broken", "dummy"]
    dummy = next(p for p in d["plugins"] if p["name"] == "dummy")
    assert dummy["kinds"] == ["generator", "importer", "ui"]
    assert dummy["panels"] == [{"id": "main", "title": "Dummy panel", "module": "/plugins/dummy/panel.js"}]
    assert "importer:boom" in d["errors"]


# ---------------------------------------------------------------- import

def test_an_importer_pack_validates_and_installs(installed, packdir):
    log = []
    done = plugins.import_from("dummy", {"pack": "pairs"}, log_lines=log)
    assert done["id"] == "pairs" and done["labs"] == ["pairs.net-pair"]
    assert (packdir / "pairs" / "net" / "pair" / "lab.yaml").is_file()
    assert "wrote pairs" in log and not any((packdir / ".incoming").iterdir())
    with pytest.raises(LabError, match="already installed"):
        plugins.import_from("dummy", {"pack": "pairs"})
    assert plugins.import_from("dummy", {"pack": "pairs"}, replace=True)["id"] == "pairs"


def test_an_import_that_fails_validation_is_not_installed(installed, packdir):
    log = []
    with pytest.raises(LabError, match="not installed"):
        plugins.import_from("broken", log_lines=log)
    assert not (packdir / "broken").exists() and not any((packdir / ".incoming").iterdir())
    assert any(l.startswith("broken.net-pair:") for l in log)


# ---------------------------------------------------------------- lessons

def test_a_generator_replaces_the_workbook_when_the_lab_still_validates(installed, packdir):
    plugins.import_from("dummy", {"pack": "pairs"})
    r = plugins.lessons("pairs.net-pair", "dummy")
    assert r["changed"] == ["README.md"]
    assert "A generated workbook." in (packdir / "pairs" / "net" / "pair" / "README.md").read_text()


def test_a_generator_whose_lab_fails_validation_changes_nothing(installed, packdir):
    plugins.import_from("dummy", {"pack": "pairs"})
    before = {f.name: f.read_bytes() for f in (packdir / "pairs" / "net" / "pair").iterdir()}
    with pytest.raises(LabError, match="not saved"):
        plugins.lessons("pairs.net-pair", "badgen")
    assert {f.name: f.read_bytes() for f in (packdir / "pairs" / "net" / "pair").iterdir()} == before
    assert not any((packdir / ".incoming").iterdir())


def test_generators_never_write_to_the_built_in_course(installed):
    with pytest.raises(LabError, match="not in an installed pack"):
        plugins.lessons("switching-spanning-tree-root", "dummy")


# ---------------------------------------------------------------- settings and secrets

def test_secret_settings_are_masked_and_never_exported(installed, packdir):
    out = plugins.save_settings("dummy", {"url": "http://example.test", "token": "s3cr3t-value"})
    assert out == {"values": {"url": "http://example.test"}, "secrets": {"token": {"set": True}}}
    assert "s3cr3t-value" not in json.dumps(plugins.settings_public("dummy"))
    sec = core.RUN_DIR / "plugins" / "dummy.secret.json"
    assert sec.stat().st_mode & 0o777 == 0o600
    assert plugins.settings("dummy")["token"] == "s3cr3t-value"   # the plugin itself gets it
    with pytest.raises(LabError, match="unknown setting"):
        plugins.save_settings("dummy", {"nope": 1})
    plugins.import_from("dummy", {"pack": "pairs"})
    data, _ = packs.export("pairs")
    with tarfile.open(fileobj=io.BytesIO(data)) as t:
        blob = b"".join(t.extractfile(m).read() for m in t.getmembers() if m.isfile())
    assert b"s3cr3t-value" not in blob and b"example.test" not in blob
    # cleared with "", kept when left out
    plugins.save_settings("dummy", {"url": "http://other.test"})
    assert plugins.settings_public("dummy")["secrets"]["token"]["set"] is True
    plugins.save_settings("dummy", {"token": ""})
    assert plugins.settings_public("dummy")["secrets"]["token"]["set"] is False


# ---------------------------------------------------------------- the HTTP API

@pytest.fixture
def server():
    srv = ThreadingHTTPServer(("127.0.0.1", 0), ui_server.Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    port = srv.server_address[1]

    def call(method, path, body=None):
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        c.request(method, path, body=None if body is None else json.dumps(body),
                  headers={"Host": f"localhost:{port}", "Content-Type": "application/json"})
        r = c.getresponse()
        data = r.read()
        c.close()
        return r.status, data
    yield call
    srv.shutdown()


def test_api_with_none_installed(none_installed, server):
    st, data = server("GET", "/api/plugins")
    assert st == 200 and json.loads(data) == {"plugins": [], "errors": {}}
    assert server("GET", "/api/plugins/dummy/settings")[0] == 404
    assert server("POST", "/api/plugins/dummy/import", {})[0] == 404
    assert server("GET", "/plugins/dummy/panel.js")[0] == 404


def test_api_static_files_and_traversal(installed, server):
    st, data = server("GET", "/plugins/dummy/panel.js")
    assert st == 200 and b"export function mount" in data
    for bad in ("/plugins/dummy/../secret.txt", "/plugins/dummy/%2e%2e/secret.txt", "/plugins/dummy/..%2fsecret.txt",
                "/plugins/dummy/", "/plugins/nope/panel.js"):
        assert server("GET", bad)[0] == 404, bad


def test_api_settings_mask_secrets(installed, server):
    st, data = server("POST", "/api/plugins/dummy/settings", {"token": "s3cr3t-value", "url": "u"})
    assert st == 200 and b"s3cr3t-value" not in data
    st, data = server("GET", "/api/plugins/dummy/settings")
    assert json.loads(data) == {"values": {"url": "u"}, "secrets": {"token": {"set": True}}}


def test_api_import_job(installed, server, packdir):
    import time
    st, data = server("POST", "/api/plugins/dummy/import", {"params": {"pack": "viaapi"}})
    jid = json.loads(data)["job"]
    deadline = time.monotonic() + 60       # #2919: a fixed 10 s was too short under CI load
    while True:
        j = json.loads(server("GET", f"/api/plugins/dummy/jobs/{jid}")[1])
        if j["state"] != "running" or time.monotonic() > deadline:
            break
        time.sleep(0.1)
    assert j["state"] == "done" and j["result"]["id"] == "viaapi", j
    assert server("GET", f"/api/plugins/broken/jobs/{jid}")[0] == 404   # a job belongs to its plugin
