# Plugins

A plugin is a Python package installed in PYITE's own Python environment. It can add:

- an **importer**, which builds a pack of labs from somewhere else (a source-of-truth database, an inventory, a
  drawing);
- a **lesson generator**, which drafts a lab's workbook;
- a **panel** in the Labs menu;
- **settings** for any of those.

PYITE finds plugins through package entry points. It never downloads or installs one. With none installed, PYITE
looks and behaves exactly as without this feature. The design record is ADR-0021.

**Installing a plugin is trusting it**, like any Python package: its code runs with the PYITE server's rights, and
its panel runs in the UI page. Install only plugins you would run as a program.

## What PYITE does with each kind

| Kind | Entry-point group | The object needs | PYITE's side |
|---|---|---|---|
| Importer | `pyite.importers` | `title`, `run(dest, params, settings, log)`; optional `params` and `settings` (JSON schemas) | `run` writes one pack folder (`pack.yaml`, modules, labs) inside `dest`, a staging folder. PYITE runs labgen on every lab with a `spec.yaml`, gives the labs uids, and validates every lab. It installs the pack only if every lab passes. |
| Lesson generator | `pyite.lesson_generators` | `title`, `generate(lab_dir, settings, log)` | `lab_dir` is a copy of the lab, inside a staged copy of its pack. The generator rewrites `README.md` (and `lab.yaml` if it wants). PYITE validates the copy and replaces the lab's files only if it passes. It works only on labs in installed packs, never on the built-in course. |
| Panel | `pyite.ui` | `title`, `static` (a folder), `panels: [{id, title, module}]` | The folder is served at `/plugins/<name>/`. Each panel is one item in the Labs menu. The item opens a dialog that imports `module` (an ES module in that folder) and calls its `mount(element, api)`. |

The entry point's name is the plugin's name: lowercase letters, digits, `-` and `_`. One package can register the
same name in several groups, and those parts then share the plugin's settings.

**Settings** live in `.run/plugins/<name>.json`. A field the settings schema marks `"format": "secret"` is kept in
`.run/plugins/<name>.secret.json` instead, mode 0600. Your plugin receives all of them, but the API only says
whether a secret is set. Neither file is part of a lab, so neither is ever in a pack export.

`log(text)` adds a line to the progress the CLI prints and the UI shows. Raise an exception to fail. PYITE then
installs or changes nothing.

## Commands and API

```
labctl plugins
labctl import-from <name> --param key=value
labctl lessons <lab> --generator <name>
```

```text
GET  /api/plugins                          the installed plugins, their panels, schemas and load errors
POST /api/plugins/<name>/import            {"params": {...}, "replace": false} -> {"job": id}
GET  /api/plugins/<name>/jobs/<id>         {"state": running|done|error, "log": [...], "result": ...}
POST /api/labs/<id>/lessons                {"generator": name} -> {"job": id, "plugin": name}
GET  /api/plugins/<name>/settings          {"values": {...}, "secrets": {"<field>": {"set": true}}}
POST /api/plugins/<name>/settings          new values; a secret given as "" is cleared, one left out is kept
GET  /plugins/<name>/<file>                the panel's static files
```

## A panel's `mount(element, api)`

`api.get(path)` and `api.post(path, body)` call PYITE's API (the path starts after `/api`). `api.hooks` is
`window.pyite.hooks`. `api.openLab(id)` closes the panel and opens a lab, and `api.close()` closes the panel. If
`mount` returns a function, PYITE calls it when the panel closes. A panel loads only same-origin files: no remote
scripts, since PYITE runs without the internet.

## A minimal plugin

`pyproject.toml`:

```text
[project]
name = "pyite-example"
version = "0.1.0"

[project.entry-points."pyite.importers"]
example = "pyite_example:importer"

[project.entry-points."pyite.ui"]
example = "pyite_example:ui"
```

`pyite_example/__init__.py`:

```text
from pathlib import Path

class Importer:
    title = "Example importer"
    params = {"type": "object", "properties": {"pack": {"type": "string"}}}

    def run(self, dest, params, settings, log):
        root = Path(dest) / params.get("pack", "example")
        ...   # write pack.yaml, a module.yaml and one lab folder (lab.yaml + README.md, or a labgen spec.yaml)
        log("wrote " + root.name)

class Ui:
    title = "Example"
    static = Path(__file__).parent / "static"          # holds panel.js
    panels = [{"id": "main", "title": "Example", "module": "panel.js"}]

importer, ui = Importer(), Ui()
```

`static/panel.js`:

```text
export async function mount(el, api) {
  const d = await api.get("/plugins");
  el.textContent = `${d.plugins.length} plugin(s) installed`;
}
```

Install it into PYITE's environment (`pip install -e .`), restart the UI server, and check `labctl plugins`.
