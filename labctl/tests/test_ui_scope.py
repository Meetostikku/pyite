"""scripts/ci/ui-scope.py: which UI tests a pull request runs (content scope vs the whole suite)."""
import importlib.util

from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

_spec = importlib.util.spec_from_file_location("ui_scope", REPO / "scripts" / "ci" / "ui-scope.py")
ui_scope = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_scope)


def _scope(monkeypatch, files, event="pull_request"):
    monkeypatch.setattr(ui_scope, "git", lambda *a: "\n".join(files) + "\n")
    return ui_scope.scope(event, "base", "head")


def test_not_a_pull_request_runs_everything(monkeypatch):
    assert _scope(monkeypatch, ["labs/ospf/README.md"], event="schedule") == ("full", [])


def test_platform_file_runs_everything(monkeypatch):
    for f in ("labctl/ui/scene.js", "scripts/ui-tests/tests/lab.spec.mjs", "images.yaml", "images/frr/Dockerfile",
              ".gitea/workflows/ci.yml", "scripts/ci/ui-scope.py"):
        assert _scope(monkeypatch, ["labs/ospf/README.md", f])[0] == "full", f


def test_content_change_scopes_to_its_labs(monkeypatch):
    from pyite import core
    lab = next(l for l in core.all_labs(include_off=True) if not l.series)
    f = str((lab.path / "README.md").relative_to(REPO))
    s, ids = _scope(monkeypatch, [f, "CHANGELOG.md", "docs/CURRICULUM.md", "labctl/ui/glossary.yaml"])
    assert s == "content" and ids == [lab.id]


def test_course_level_file_names_no_labs(monkeypatch):
    assert _scope(monkeypatch, ["labs/_checkins/x.yaml", "CHANGELOG.md"]) == ("content", [])


def test_many_labs_stay_on_the_content_specs(monkeypatch):
    # #2022: past MAX_IDS the overlap specs scan every lab (ids None), but the platform specs still don't run
    monkeypatch.setattr(ui_scope, "changed_ids", lambda files: [f"lab-{i}" for i in range(ui_scope.MAX_IDS + 1)])
    assert _scope(monkeypatch, ["labs/ospf/README.md"]) == ("content", None)


def test_main_prints_every_content_spec_for_many_labs(monkeypatch, capsys):
    monkeypatch.setattr(ui_scope, "scope", lambda *a: ("content", None))
    monkeypatch.setattr(ui_scope.sys, "argv", ["ui-scope.py", "pull_request", "base", "head"])
    ui_scope.main()
    out = dict(line.split("=", 1) for line in capsys.readouterr().out.splitlines())
    assert out["scope"] == "content" and out["ids"] == ""
    assert all(f"tests/{n}.spec.mjs" in out["specs"] for n in ui_scope.SPECS)   # overlap specs included, no filter


def test_browser_only_runs_no_labctl_specs(monkeypatch):
    # test-regime review #5: the labctl Playwright specs never load browser/dist
    assert _scope(monkeypatch, ["browser/web/index.html", "browser/topics.json"]) == ("browser", [])
    assert _scope(monkeypatch, ["browser/build.py", "CHANGELOG.md", "docs/BROWSER.md"]) == ("browser", [])


def test_browser_with_labs_or_platform_does_not_skip(monkeypatch):
    assert _scope(monkeypatch, ["browser/web/index.html", "labctl/ui/scene.js"])[0] == "full"
    assert _scope(monkeypatch, ["browser/web/index.html", "labs/_checkins/x.yaml"])[0] == "full"
    assert _scope(monkeypatch, ["docs/CURRICULUM.md"])[0] == "content"   # docs only: unchanged


def test_main_prints_no_specs_for_browser(monkeypatch, capsys):
    monkeypatch.setattr(ui_scope, "scope", lambda *a: ("browser", []))
    monkeypatch.setattr(ui_scope.sys, "argv", ["ui-scope.py", "pull_request", "base", "head"])
    ui_scope.main()
    out = dict(line.split("=", 1) for line in capsys.readouterr().out.splitlines())
    assert out["scope"] == "browser" and out["specs"] == ""
