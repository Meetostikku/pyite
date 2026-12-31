"""A lab's workbook as a containerlab lab guide, and labctl buttons on the extension's canvas.

`labctl guide <lab> --write` writes, next to the lab's committed <id>.clab.yml:

- <id>.clab.md: the README as a lab guide (https://github.com/srl-labs/containerlab-app/blob/main/docs/guides/lab-guides.md).
  `##` headings are its steps. Command blocks keep their commands exactly and only change their fence:
    ```bash on:<host>   -> ```sh terminal=<host>   (typed into the host's shell)
    ```bash on:<frr>    -> ```sh exec=<frr>        (one command: sh -c '<the lines>')
    ```on:<frr>         -> ```sh exec=<frr>        (vtysh -c '<line>' -c '<line>' ...)
  A block with a <placeholder> to fill in stays a copy-only block. Figures, show cards, quizzes and
  diagrams are PYITE UI features: each becomes a one-line pointer to the lab in the PYITE UI.
  Lab guides render no HTML and have nothing collapsible, so <details> boxes change shape: a "Going
  deeper" box becomes a bold heading and its text; an answer moves to a last "Answers" step, with a
  numbered pointer where it was, so it doesn't give a prediction away. In a troubleshooting lab every box
  moves there: its folds explain the faults (#1854).
  "Do the same on `r3`" (or "on `r2` and `r3`") right after a command block gets that block again, for
  those nodes, so the other router has its own Run button.
- the script buttons in <id>.clab.yml.annotations.json (node positions there are kept): Check, Solve and
  Reset, each running labctl on the lab host.

The guide is generated: edit the README, then write it again.
"""
from __future__ import annotations

import json
import re
import shlex

from . import clabsrc, core
from .vblocks import workbook_of
from . import store   # labs/ and packs/ through the root helper where this process can't write (#2903)

UI = "http://localhost:8080/#{id}"
FENCE = re.compile(r"^```([^\n]*)\n(.*?)^```[ \t]*$", re.M | re.S)
UI_ONLY = {"figure": "a figure", "show": "an animation", "quiz": "a quiz", "mermaid": "a diagram",
           "vendors": "the same commands on other vendors", "flow": "a flow", "ladder": "a ladder"}
DETAILS = re.compile(r"^([ \t]*)<details[^>\n]*>[ \t]*<summary>(.*?)</summary>[ \t]*\n(.*?)^[ \t]*</details>[ \t]*$",
                     re.M | re.S)
SAME = re.compile(r"^Do the same on (`[\w-]+`(?:(?:,| and|, and) `[\w-]+`)*)( \([^()\n]*\))?([.,:;]?)[ \t]*([^\n]*(?:\n(?=[^\n])[^\n]*)*)", re.M)
PLACEHOLDER = re.compile(r"<[a-zA-Z][^<>\n]*>")
BUTTONS = [
    ("pyite-check", "Check", "sudo labctl check {id}", "dialog", "check", "#2e7d32"),
    ("pyite-solve", "Start solved", "sudo labctl solve {id}", "terminal", "play", "#6a1b9a"),
    ("pyite-reset", "Reset", "sudo labctl reset {id}", "terminal", "refresh", "#c62828"),
]
NEXT = ("pyite-next", "Next lab", "sudo labctl next {id}", "terminal", "arrow-right", "#1565c0")   # a series only


def buttons(lab: core.Lab) -> list[tuple]:
    """A series' buttons act on the lab it is at (labctl check <series-id>), and it has Next lab too."""
    return BUTTONS + [NEXT] if lab.series else BUTTONS


# A router block is typed into the node's terminal: into its CLI, as the learner would type it, then out
# again, so the terminal is back at the shell for the next block (`end` is harmless outside config mode).
CLI = {"frr": ("vtysh", ["end", "exit"]), "srl": ("sr_cli", ["quit"])}


def _cli_block(node: str, kind: str, lines: list[str]) -> str:
    enter, leave = CLI[kind]
    if kind == "frr" and (lines[-1:] == ["end"] or not any(l.split()[0] in ("configure", "conf") for l in lines)):
        leave = ["exit"]
    return f"```sh terminal={node}\n" + "\n".join([enter, *lines, *leave]) + "\n```"


def _vtysh_lines(lines: list[str]) -> list[str] | None:
    """The commands of a shell block made only of `vtysh -c '<cmd>' [-c ...]` lines, or None."""
    out = []
    for line in lines:
        try:
            w = shlex.split(line)
        except ValueError:
            return None
        if len(w) < 3 or w[0] != "vtysh" or len(w) % 2 == 0 or any(w[i] != "-c" for i in range(1, len(w), 2)):
            return None
        out += w[2::2]
    return out or None


def _block(lab: core.Lab, info: str, body: str) -> str:
    words = info.split()
    lang = words[0] if words else ""
    on = next((w[3:] for w in words if w.startswith("on:")), None)
    if lang.startswith("on:"):
        on, lang = lang[3:], "vtysh"
    if lang in UI_ONLY and not on:
        return f"> *{UI_ONLY[lang].capitalize()} here in the PYITE workbook: [open the lab in the PYITE UI]({UI.format(id=lab.id)}).*"
    if on is None:
        return f"```{info}\n{body}```"
    nodes = [n for n in re.split(r"[,\s]+", on.strip()) if n]
    unknown = [n for n in nodes if n not in lab.nodes]
    kinds = {core.family(lab.nodes[n]["kind"]) for n in nodes if n in lab.nodes}
    if unknown or len(kinds) != 1 or PLACEHOLDER.search(body):
        return f"```sh\n{body}```"   # copy only: fill in the placeholder, or run it where it says
    kind = kinds.pop()
    lines = [l for l in body.splitlines() if l.strip() and not l.lstrip().startswith("#")]
    if lang != "vtysh" and kind == "frr":
        bare = _vtysh_lines(lines)   # a shell block of nothing but `vtysh -c '...'`: show the commands themselves
        if bare:
            lang, lines = "vtysh", bare
    if lang == "vtysh":
        if kind not in CLI:
            return f"```sh\n{body}```"
        return "\n\n".join(_cli_block(n, kind, [l.strip() for l in lines]) for n in nodes)
    if kind == "host":
        return f"```sh terminal={','.join(nodes)}\n{body}```" if len(nodes) == 1 else f"```sh\n{body}```"
    if kind == "frr":
        return f"```sh exec={','.join(nodes)}\nsh -c {shlex.quote(chr(10).join(lines))}\n```"
    return f"```sh\n{body}```"


def _details(body: str, troubleshooting: bool = False) -> str:
    """<details> boxes as plain Markdown: answers to a last step, the rest inline under a bold heading. In a
    troubleshooting lab every box goes to the last step: its folds explain the faults (#1854)."""
    answers: list[str] = []

    def one(m: re.Match) -> str:
        indent, summary, text = m.group(1), m.group(2).strip(), m.group(3)
        text = "\n".join(l[len(indent):] if l.startswith(indent) else l.lstrip() for l in text.splitlines()).strip("\n")
        if summary.lower().startswith("answer"):
            answers.append(text)
            return f"{indent}*Answer {len(answers)}: in the last step, Answers.*"
        if troubleshooting:
            answers.append(f"*{summary}*\n\n{text}")
            return f"{indent}*{summary}: Answer {len(answers)}, in the last step, Answers.*"
        return f"{indent}**{summary}**\n\n" + "\n".join(f"{indent}{l}" if l else "" for l in text.splitlines())

    body = DETAILS.sub(one, body).rstrip("\n")
    if answers:
        body += "\n\n## Answers\n\n" + "\n\n".join(f"**Answer {i}.** {a}" for i, a in enumerate(answers, 1))
    return body + "\n"


def _repeats(body: str) -> str:
    """'Do the same on `r3`' after a command block: the block again for r3, so it can be run there too."""
    out, last = [], 0
    for m in SAME.finditer(body):
        prev = None
        for f in FENCE.finditer(body, 0, m.start()):
            lang = f.group(1).split()[0] if f.group(1).split() else ""
            if lang not in UI_ONLY:
                prev = f
        between = body[prev.end():m.start()] if prev else ""
        info = prev.group(1).strip() if prev else ""
        on = next((w for w in info.split() if w.startswith("on:")), None)
        if not on or "\n#" in between:
            continue
        nodes = ",".join(re.findall(r"`([\w-]+)`", m.group(1)))
        rest = m.group(4).strip()
        rest = rest[0].upper() + rest[1:] if rest else ""
        block = f"```{info.replace(on, 'on:' + nodes)}\n{prev.group(2)}```"
        out += [body[last:m.start()], f"Do the same on {m.group(1)}{m.group(2) or ''}:\n\n{block}" + (f"\n\n{rest}" if rest else "")]
        last = m.end()
    return "".join(out) + body[last:]


def _body(lab: core.Lab) -> str:
    readme = workbook_of(lab) or ""
    body = re.sub(r"\A# [^\n]*\n+", "", readme)               # the guide's title comes from front matter
    body = _repeats(_details(body, core.is_troubleshooting(lab)))
    return FENCE.sub(lambda m: _block(lab, m.group(1).strip(), m.group(2)), body)


def _objectives(lab: core.Lab) -> str:
    """What the learner will be able to do (lab.yaml objectives, ICD §4.1), as the web UI shows it under the title."""
    if core.is_troubleshooting(lab):   # an objective can name the fault, so troubleshooting guides don't list them
        return ""
    obj = [str(o) for o in lab.data.get("objectives") or []]
    return (f"**In this lab you will**\n\n" + "".join(f"- {o}\n" for o in obj) + "\n") if obj else ""


def guide(lab: core.Lab) -> str:
    """The lab guide; a series' guide is all its labs, one after the other, each starting with a step
    that says how to get there (the series deploys at its first lab, Next lab moves it on)."""
    labs = core.load_series(lab.series["path"]) if lab.series else [lab]
    title = lab.series["title"] if lab.series else lab.title
    dur = sum(int(l.data.get("duration") or 0) for l in labs)
    front = (["---", "# Generated by `labctl guide` from this lab's README: edit that, then write it again.",
              f"title: {json.dumps(title, ensure_ascii=False)}"] + ([f"duration: {dur}m"] if dur else []) + ["---", ""])
    ref = lab.series["id"] if lab.series else lab.id
    names = ("**Check**, **Start solved**, **Reset** and **Next lab**" if lab.series
             else "**Check**, **Start solved** and **Reset**")
    intro = (f"*Figures, animations, quizzes, captures and the viewer are in the "
             f"[PYITE UI]({UI.format(id=ref)}); {names} are buttons on the canvas.*\n\n")
    if not lab.series:
        return "\n".join(front) + intro + _objectives(lab) + _body(lab)
    parts = []
    for n, l in enumerate(labs, 1):
        how = ("The lab starts here when you deploy it." if n == 1 else
               f"Press **Next lab** on the canvas when you finish lab {n - 1} (or run `sudo labctl next {ref}`): "
               f"the routers keep running, and this lab's starting changes are applied.")
        body = _body(l).replace("\n## Answers\n", f"\n## Lab {n} answers\n")
        body = body.replace("*Answer ", f"*Lab {n}, answer ").replace("in the last step, Answers.*",
                                                                       f"in the step Lab {n} answers.*")
        parts.append(f"## Lab {n} of {len(labs)}: {l.title}\n\n{how}\n\n{_objectives(l)}{body.strip()}\n")
    return "\n".join(front) + intro + "\n".join(parts)


def annotations(lab: core.Lab, current: dict) -> dict:
    """The annotations file with PYITE's script buttons (re)placed to the right of the topology."""
    ann = dict(current)
    xs = [n["pos"][0] for n in lab.nodes.values() if n.get("pos")] or [0]
    ys = [n["pos"][1] for n in lab.nodes.values() if n.get("pos")] or [0]
    x0, y0 = max(xs) + 180, min(ys)
    bs = buttons(lab)
    ours = {b[0] for b in BUTTONS + [NEXT]}
    keep = [b for b in ann.get("scriptButtonAnnotations") or [] if b.get("id") not in ours]
    ref = lab.series["id"] if lab.series else lab.id
    for i, (bid, label, script, output, icon, color) in enumerate(bs):
        keep.append({"id": bid, "label": label, "position": {"x": x0, "y": y0 + 60 * i},
                     "script": script.format(id=ref), "output": output, "icon": icon, "color": color,
                     "timeoutSeconds": 600})
    ann["scriptButtonAnnotations"] = keep
    return ann


def write(lab: core.Lab) -> list[str]:
    topo = lab.clab_source
    if not topo:
        raise core.LabError(f"{lab.id} has no committed .clab.yml (labctl clab {lab.id} --migrate makes one)")
    g = topo.with_name(topo.name.removesuffix(".clab.yml") + ".clab.md")
    store.write_text(g, guide(lab))
    a = clabsrc.annotations_path(topo)
    store.write_text(a, json.dumps(annotations(lab, clabsrc.read_annotations(topo)), indent=2, ensure_ascii=False) + "\n")
    return [str(g), str(a)]
