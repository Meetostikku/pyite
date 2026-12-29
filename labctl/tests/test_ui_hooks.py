"""The UI's hook API (labctl/ui/hooks.js, ADR-0012): its defaults under node (skipped where node isn't
installed), its place in index.html, and that VS Code's scripts use it instead of app.js's globals."""
import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
UI = REPO / "labctl" / "ui"
MEDIA = REPO / "vscode" / "media"


def run(js: str):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    boot = f"globalThis.window = globalThis; require({json.dumps(str(UI / 'hooks.js'))}); const H = window.pyite.hooks;"
    out = subprocess.run([node, "-e", f"{boot} (async () => console.log(JSON.stringify(await ({js}))))()"],
                         capture_output=True, text=True, timeout=20, check=True)
    return json.loads(out.stdout)


def test_defaults_before_app_js_answers():
    r = run("""(async () => ({version: H.version, hosts: ["chooseLayout", "placePanel", "onNodeOpen", "onTerminal", "onNextLab",
               "onDownload", "onWireshark", "chooseLearner"].map(H._host), preset: H._preset("x"),
               state: H.labState.get(), learner: H.profile.get(), panels: H.panels.list(), links: H.topology.links(),
               open: H.panels.open("checks"), use: await H.profile.use("x").then(() => "resolved")}))()""")
    assert r == {"version": 1, "hosts": [None] * 8, "preset": None, "state": None, "learner": None,
                 "panels": [], "links": [], "open": None, "use": "resolved"}


def test_a_host_registers_and_app_js_answers():
    r = run("""(async () => {
      H.onWireshark(() => 1, {label: "W"}); H.layoutPreset("p", dv => dv);
      const one = typeof H._host("onWireshark"), opts = H._opts("onWireshark"), preset = typeof H._preset("p");
      H.onWireshark(null);
      let n = 0, got = null; const off = H.labState.subscribe(s => { n++; got = s; });
      H._provide({labState: {get: () => ({id: "lab1"})}, topology: {links: () => ["l1", "l2"]}});
      H._changed(); H._changed();                       // one notice for a burst, after it
      const sync = n; await null; await null;
      off(); H._changed(); await null; await null;
      return {one, opts, preset, gone: H._host("onWireshark"), sync, n, got, links: H.topology.links()};
    })()""")
    assert r == {"one": "function", "opts": {"label": "W"}, "preset": "function", "gone": None,
                 "sync": 0, "n": 1, "got": {"id": "lab1"}, "links": ["l1", "l2"]}


def test_index_loads_hooks_before_app_js():
    srcs = re.findall(r'<script src="([^"]+)"', (UI / "index.html").read_text())
    assert "hooks.js" in srcs and srcs.index("hooks.js") < srcs.index("app.js")


def test_vscode_scripts_replace_no_app_js_function():
    """embed.js and host.js go through window.pyite.hooks, not by assigning app.js's globals."""
    app = (UI / "app.js").read_text()
    names = set(re.findall(r"^(?:async )?function (\w+)", app, re.M))
    for f in ("embed.js", "host.js"):
        text = (MEDIA / f).read_text()
        bad = sorted(n for n in names if re.search(rf"window\.{n}\s*=(?!=)", text))
        assert not bad, f"{f} replaces app.js functions {bad}: register a hook (labctl/ui/hooks.js) instead"
